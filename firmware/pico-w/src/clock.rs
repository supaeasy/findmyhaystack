// Two whole sectors in the flashed image. A new UF2 resets the journal.
// Each record gets a fresh page. Never erase the sector containing the
// most recent committed record during rollover.
use embassy_rp::{
    flash::{Blocking, Flash},
    peripherals::FLASH,
};
use tracker::rolling::{checkpoint, restore};

const SIZE: usize = if cfg!(pico2) {
    4096 * 1024
} else {
    2048 * 1024
};
type Storage = Flash<'static, FLASH, Blocking, SIZE>;
const PAGE: u32 = 256;
const SECTOR: u32 = 4096;
const PAGES: u32 = 32;
#[repr(C, align(4096))]
struct Journal([u8; 8192]);
#[used]
#[unsafe(link_section = ".rodata.tracker_clock")]
static JOURNAL: Journal = Journal([0xff; 8192]);

pub struct Clock {
    flash: Storage,
    base: u32,
    next: u32,
    boot: u32,
    saved: u32,
}
impl Clock {
    pub fn open(pin: embassy_rp::Peri<'static, FLASH>) -> Result<Self, ()> {
        let mut flash = Storage::new_blocking(pin);
        let base = core::ptr::addr_of!(JOURNAL) as u32 - 0x10000000;
        if base % SECTOR != 0 || base + 8192 > SIZE as u32 {
            return Err(());
        }
        let mut boot = 0;
        let mut next = 0;
        for page in 0..PAGES {
            let mut record = [0; 8];
            flash
                .blocking_read(base + page * PAGE, &mut record)
                .map_err(|_| ())?;
            if let Some(t) = restore(record)
                && t > boot
            {
                boot = t;
                next = (page + 1) % PAGES;
            }
        }
        Ok(Self {
            flash,
            base,
            next,
            boot,
            saved: boot,
        })
    }
    pub fn now(&mut self) -> Result<u32, ()> {
        let elapsed = self
            .boot
            .checked_add(embassy_time::Instant::now().as_secs() as u32)
            .ok_or(())?;
        if elapsed - self.saved >= 300 {
            let mut offset = self.next * PAGE;
            // Skip any incomplete write left by a power failure.
            while offset % SECTOR != 0 {
                let mut bytes = [0; 8];
                self.flash
                    .blocking_read(self.base + offset, &mut bytes)
                    .map_err(|_| ())?;
                if bytes == [255; 8] {
                    break;
                }
                offset = (offset + PAGE) % (PAGES * PAGE);
            }
            let address = self.base + offset;
            if offset % SECTOR == 0 {
                self.flash
                    .blocking_erase(address, address + SECTOR)
                    .map_err(|_| ())?;
            }
            let mut page = [255; 256];
            page[..8].copy_from_slice(&checkpoint(elapsed));
            self.flash.blocking_write(address, &page).map_err(|_| ())?;
            let mut readback = [0; 8];
            self.flash
                .blocking_read(address, &mut readback)
                .map_err(|_| ())?;
            if restore(readback) != Some(elapsed) {
                return Err(());
            }
            self.saved = elapsed;
            self.next = (offset / PAGE + 1) % PAGES;
        }
        Ok(elapsed)
    }
}
