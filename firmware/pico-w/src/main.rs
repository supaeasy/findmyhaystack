#![no_std]
#![no_main]
#[cfg(feature = "rolling")]
mod clock;

use aligned::{A4, Aligned};
use bt_hci::{
    cmd::{SyncCmd, controller_baseband::Reset, le::*},
    controller::{Controller, ExternalController},
    param::*,
};
use cyw43_pio::{DEFAULT_CLOCK_DIVIDER, PioSpi};
use cyw43_setup::{CLM, FW, NVRAM};
use embassy_futures::join::join;
use embassy_rp::{
    bind_interrupts, dma,
    gpio::{Level, Output},
    peripherals::{DMA_CH0, PIO0},
    pio,
};
use embassy_time::{Duration as Timeout, Timer, with_timeout};
use panic_halt as _;

bind_interrupts!(struct Irqs {
    PIO0_IRQ_0 => pio::InterruptHandler<PIO0>;
    DMA_IRQ_0 => dma::InterruptHandler<DMA_CH0>;
});

static BT: Aligned<A4, [u8; 6164]> = Aligned(*cyw43_firmware::CYW43_43439A0_BTFW);
type Radio<'a> = ExternalController<cyw43::bluetooth::BtDriver<'a>, 1>;

fn parameters(ms: u32) -> LeSetAdvParams {
    let interval = Duration::from_millis(ms);
    LeSetAdvParams::new(
        interval,
        interval,
        AdvKind::AdvNonconnInd,
        AddrKind::RANDOM,
        AddrKind::PUBLIC,
        BdAddr::new([0; 6]),
        AdvChannelMap::ALL,
        AdvFilterPolicy::Unfiltered,
    )
}

async fn advertise(
    radio: &Radio<'_>,
    ctl: &mut cyw43::Control<'_>,
    #[cfg(feature = "rolling")] flash: embassy_rp::Peri<'static, embassy_rp::peripherals::FLASH>,
) -> Result<(), ()> {
    #[cfg(feature = "rolling")]
    let mut clock = clock::Clock::open(flash)?;
    #[cfg(feature = "rolling")]
    let schedule =
        tracker::rolling::Schedule::parse(include_bytes!(env!("TRACKER_IDENTITY"))).ok_or(())?;
    macro_rules! send {
        ($cmd:expr) => {
            with_timeout(Timeout::from_secs(3), $cmd.exec(radio))
                .await
                .map_err(|_| ())?
                .map_err(|_| ())?
        };
    }
    send!(Reset::new());
    // Some controllers still enforce the older 100 ms minimum for ADV_NONCONN_IND.
    // Retry only on a completed command, never while a command is outstanding.
    let mut fast = cfg!(feature = "fixed-power");
    let mut first = true;
    let normal_ms = if cfg!(feature = "dual") { 1000 } else { 250 };
    if fast {
        fast = with_timeout(Timeout::from_secs(3), parameters(20).exec(radio))
            .await
            .map_err(|_| ())?
            .is_ok();
    }
    if !fast {
        send!(parameters(if cfg!(feature = "fixed-power") {
            100
        } else {
            normal_ms
        }));
    }
    #[cfg(not(feature = "dual"))]
    let mut cycle = 0u16;
    loop {
        for second in [false, true] {
            #[cfg(all(feature = "dual", not(feature = "rolling")))]
            let f = tracker::dual_frame(include_bytes!(env!("TRACKER_IDENTITY")), second);
            #[cfg(feature = "rolling")]
            let f = match schedule.frame(clock.now()?, second) {
                Some(frame) => frame,
                // Once the precomputed list expires, keep Apple functional.
                None if second => continue,
                None => return Err(()),
            };
            #[cfg(not(feature = "dual"))]
            let f = tracker::frame(cfg!(pico2), second, cycle);
            send!(LeSetRandomAddr::new(BdAddr::new(f.address)));
            send!(LeSetAdvData::new(f.len, f.data));
            if first && fast {
                // A controller may defer parameter validation until enable.
                if with_timeout(Timeout::from_secs(3), LeSetAdvEnable::new(true).exec(radio))
                    .await
                    .map_err(|_| ())?
                    .is_err()
                {
                    fast = false;
                    send!(parameters(100));
                    send!(LeSetAdvEnable::new(true));
                }
            } else {
                send!(LeSetAdvEnable::new(true));
            }
            first = false;
            ctl.gpio_set(0, !second).await;
            let slot_ms = match (cfg!(feature = "fixed-power"), fast, cfg!(feature = "dual")) {
                (true, true, _) => 500,
                (true, false, _) => 1000,
                (_, _, true) => 10_000,
                _ => 5000,
            };
            Timer::after_millis(slot_ms).await;
            send!(LeSetAdvEnable::new(false));
        }
        #[cfg(not(feature = "dual"))]
        {
            cycle = cycle.wrapping_add(1);
        }
    }
}

#[embassy_executor::main]
async fn main(_spawner: embassy_executor::Spawner) {
    let p = embassy_rp::init(Default::default());
    let mut pio = pio::Pio::new(p.PIO0, Irqs);
    let power = Output::new(p.PIN_23, Level::Low);
    let cs = Output::new(p.PIN_25, Level::High);
    let spi = PioSpi::new(
        &mut pio.common,
        pio.sm0,
        DEFAULT_CLOCK_DIVIDER,
        pio.irq0,
        cs,
        p.PIN_24,
        p.PIN_29,
        dma::Channel::new(p.DMA_CH0, Irqs),
    );
    let mut state = cyw43::State::new();
    let (_net, bt, mut ctl, runner) =
        cyw43::new_with_bluetooth(&mut state, power, spi, &FW, &BT, &NVRAM).await;
    let radio = ExternalController::<_, 1>::new(bt);
    // The controller read loop dispatches command completions to the sender.
    let receive = async {
        let mut buf = [0; 512];
        loop {
            let _ = radio.read(&mut buf).await;
        }
    };
    let beacon = async {
        ctl.init(CLM).await;
        if advertise(
            &radio,
            &mut ctl,
            #[cfg(feature = "rolling")]
            p.FLASH,
        )
        .await
        .is_err()
        {
            loop {
                for on in [true, false] {
                    ctl.gpio_set(0, on).await;
                    Timer::after_millis(150).await;
                }
            }
        }
    };
    join(runner.run(), join(receive, beacon)).await;
}
