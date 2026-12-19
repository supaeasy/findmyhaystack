/*
 * findmyhaystack firmware for nRF51 / nRF52 (nRF52810: see nrf52810/)
 *
 * Advertises in Apple's Find My network (OpenHaystack keys) and in Google's Find Hub network
 * (FMDN), alternating between both. Either network can be left out by not patching it; then the
 * tag behaves exactly like a single-network tag.
 *
 * Keys and settings are patched into the binary after the build (patch_firmware.py or
 * FindMyHaystack Studio):
 *   - Apple: up to MAX_KEYS public keys, rotated every few minutes ("rolling keys")
 *   - Google, static: one 20 byte EID that never changes
 *   - Google, rolling: the 32 byte identity key (EIK) and the time counter at flashing time;
 *     the tag then computes a new EID every 1024 seconds, like a commercial Find Hub tracker
 *
 * Based on the Macless Haystack / acalatrava openhaystack-alternative firmware.
 */
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#ifdef FMH_NRF52810
#include "nrf52810/platform.h"
#else
#include "ble_stack.h"
#include "app_timer.h"
#endif
#include "openhaystack.h"
#include "findhub.h"
#include "fmdn_eid.h"
#include "battery.h"
#include "nrf_soc.h"

/*
 * Advertising intervals if not patched. Google asks for at least one advertisement every 2 seconds. With both
 * networks each one is silent half of the time, so 1 second sends as many.
 */
#define DEFAULT_APPLE_INTERVAL_MS 5000       // Apple only
#define DEFAULT_GOOGLE_INTERVAL_MS 2000      // Google only
#define DEFAULT_INTERVAL_DUAL_MS 1000        // each of them, with both networks
#define MIN_ADV_INTERVAL_MS 100              // lowest interval for non-connectable advertising (BLE 4.x)
#define MAX_ADV_INTERVAL_MS 10000
#define DEFAULT_NETWORK_SWITCH_SECONDS 10    // how long each network is advertised before switching (if not patched)
#define MIN_NETWORK_SWITCH_SECONDS 2
#define MAX_NETWORK_SWITCH_SECONDS 60
#define IDLE_TICK_INTERVAL_SECONDS 60        // timer period if only one network is used
#define DEFAULT_KEY_CHANGE_INTERVAL_MINUTES 30 // how often to rotate to the next Apple key (if not patched)
#define BATTERY_UPDATE_INTERVAL_HOURS 24     // how often to refresh the battery status
#define CLOCK_SAVE_INTERVAL_SECONDS (30 * 60) // how often the Google time counter is saved to flash
#define MAX_KEYS 50                          // maximum number of Apple keys to rotate through
#define APPLE_KEY_LENGTH 28

#define APP_TIMER_PRESCALER 0
#define APP_TIMER_OP_QUEUE_SIZE 4

#if defined(NRF52)
#define FLASH_PAGE_SIZE 4096
#else
#define FLASH_PAGE_SIZE 1024
#endif
#define CLOCK_STORE_WORDS (FLASH_PAGE_SIZE / 4)

#ifndef FMH_NRF52810
APP_TIMER_DEF(m_tick_timer_id);
#endif

/* Patched data lives in flash. 'const volatile' alone is not enough for every GCC version, so name the section. */
#define IN_FLASH(name) __attribute__((used, section(".rodata." name)))

/*
 * Apple Find My: space for MAX_KEYS public keys, patched into the binary after the build.
 * Kept in flash (const) to save RAM; volatile so the compiler never folds the placeholder.
 */
static const volatile char public_key[MAX_KEYS][APPLE_KEY_LENGTH] __attribute__((nonstring)) IN_FLASH("fmh_apple") = {
    "OFFLINEFINDINGPUBLICKEYHERE!",
};

/*
 * Google Find Hub, static mode: 20 byte EID, patched into the binary after the build.
 */
static const volatile char google_eid[FINDHUB_EID_LENGTH] __attribute__((nonstring)) IN_FLASH("fmh_google") = "GOOGLE_FINDHUB_EID!!";

/*
 * Settings block, patched after the build. Layout (little endian):
 *   0..15   magic "FMH_CONFIG_V1!!!" (stays in place)
 *   16      flags: bit 0 = Google rolling EIDs
 *   17      reserved
 *   18..19  Apple key change interval in minutes (0 = default)
 *   20..23  Google time counter (seconds since pairing) at the time of flashing
 *   24..55  Google identity key (EIK), rolling mode only
 *   56..57  Google advertising interval in milliseconds (0 = DEFAULT_GOOGLE_INTERVAL_MS / DEFAULT_INTERVAL_DUAL_MS)
 *   58..59  Apple advertising interval in milliseconds (0 = DEFAULT_APPLE_INTERVAL_MS / DEFAULT_INTERVAL_DUAL_MS)
 *   60..61  seconds until the tag switches to the other network (0 = DEFAULT_NETWORK_SWITCH_SECONDS)
 *   62..63  reserved
 */
#define CFG_FLAGS 16
#define CFG_APPLE_KEY_CHANGE 18
#define CFG_GOOGLE_COUNTER 20
#define CFG_GOOGLE_EIK 24
#define CFG_GOOGLE_INTERVAL 56
#define CFG_APPLE_INTERVAL 58
#define CFG_NETWORK_SWITCH 60
#define CFG_FLAG_GOOGLE_ROLLING 0x01
static const volatile uint8_t fmh_config[64] __attribute__((aligned(4))) IN_FLASH("fmh_config") = "FMH_CONFIG_V1!!!";

/*
 * Flash page that keeps the Google time counter across resets (battery change). Part of the
 * image, so every flashing starts it empty (0xFF). Values are appended, the page is erased when full.
 */
static const volatile uint32_t clock_store[CLOCK_STORE_WORDS]
    __attribute__((aligned(FLASH_PAGE_SIZE))) IN_FLASH("fmh_clock") = {[0 ... CLOCK_STORE_WORDS - 1] = 0xFFFFFFFF};

typedef enum { NETWORK_APPLE, NETWORK_GOOGLE } network_t;

static int last_filled_index = -1;
static int current_index = 0;
static bool apple_enabled = false;
static bool google_enabled = false;
static bool google_rolling = false;
static network_t current_network = NETWORK_APPLE;

static uint8_t apple_addr[6];
static uint8_t apple_adv[31];
static uint8_t apple_adv_len = 0;
static uint8_t google_addr[6];
static uint8_t google_adv[31];
static uint8_t google_adv_len = 0;

static uint32_t key_change_seconds = DEFAULT_KEY_CHANGE_INTERVAL_MINUTES * 60;
static uint32_t google_interval_ms;
static uint32_t apple_interval_ms;
static uint32_t tick_seconds = 0;
static uint32_t seconds_since_key_change = 0;
static uint32_t seconds_since_battery_update = 0;
static uint32_t seconds_since_clock_save = 0;

/* Google rolling mode */
static uint8_t google_eik[FMDN_EIK_LENGTH];
static volatile uint32_t google_counter = 0;   // seconds since pairing, advanced by the tick timer
static uint32_t google_counter_window = 0xFFFFFFFF; // rotation window of the current EID
static uint32_t clock_save_value;               // must stay valid while the SoftDevice writes it

/* Work requested by the tick timer (interrupt context), done in the main loop */
static volatile bool pending_tick = false;

static uint32_t cfg_u16(int offset)
{
    return (uint32_t)fmh_config[offset] | ((uint32_t)fmh_config[offset + 1] << 8);
}

static uint32_t cfg_u32(int offset)
{
    return cfg_u16(offset) | (cfg_u16(offset + 2) << 16);
}

/* A setting of two bytes: the default if it is 0, otherwise kept within its limits */
static uint32_t cfg_limited(int offset, uint32_t default_value, uint32_t min, uint32_t max)
{
    uint32_t value = cfg_u16(offset);

    if (value == 0)
        return default_value;
    if (value < min)
        return min;
    return value > max ? max : value;
}

/* The placeholders are compared byte by byte, so the marker strings exist only once in the binary */
static bool apple_key_is_placeholder(void)
{
    return public_key[0][0] == 'O' && public_key[0][1] == 'F' && public_key[0][2] == 'F' &&
           public_key[0][3] == 'L' && public_key[0][4] == 'I' && public_key[0][5] == 'N';
}

static bool google_eid_is_placeholder(void)
{
    return google_eid[0] == 'G' && google_eid[1] == 'O' && google_eid[2] == 'O' &&
           google_eid[3] == 'G' && google_eid[4] == 'L' && google_eid[5] == 'E';
}

static bool key_is_empty(int index)
{
    for (int i = 0; i < APPLE_KEY_LENGTH; i++)
    {
        if (public_key[index][i] != 0)
        {
            return false;
        }
    }
    return true;
}

static void prepare_apple_key(void)
{
    char key[APPLE_KEY_LENGTH];
    for (int i = 0; i < APPLE_KEY_LENGTH; i++)
    {
        key[i] = public_key[current_index][i];
    }
    apple_adv_len = setAdvertisementKey(key, apple_addr, apple_adv);
    updateBatteryLevel(apple_adv);
}

static void prepare_google_eid(const uint8_t *eid)
{
    google_adv_len = findhub_build_advertisement(eid, google_adv);
    findhub_build_address(eid, google_addr);
}

/* Rolling mode: computes the EID of the current window. Returns true if it changed. */
static bool update_rolling_eid(void)
{
    uint8_t eid[FMDN_EID_LENGTH];
    uint32_t counter = google_counter;
    uint32_t window = counter & ~(FMDN_ROTATION_PERIOD - 1);

    if (window == google_counter_window)
    {
        return false;
    }
    if (!fmdn_compute_eid(google_eik, counter, eid))
    {
        return false;
    }
    google_counter_window = window;
    prepare_google_eid(eid);
    return true;
}

/* Latest counter value saved in the clock page, 0 if none */
static uint32_t load_saved_counter(void)
{
    uint32_t value = 0;
    for (int i = 0; i < CLOCK_STORE_WORDS && clock_store[i] != 0xFFFFFFFF; i++)
    {
        value = clock_store[i];
    }
    return value;
}

/* Appends the counter to the clock page (asynchronous, done by the SoftDevice) */
static void save_counter(void)
{
    int free_index = -1;
    for (int i = 0; i < CLOCK_STORE_WORDS; i++)
    {
        if (clock_store[i] == 0xFFFFFFFF)
        {
            free_index = i;
            break;
        }
    }
    if (free_index < 0)
    {
        /* Page full: erase it now and save with the next tick, a reset in between would lose the clock */
        sd_flash_page_erase((uint32_t)clock_store / FLASH_PAGE_SIZE);
        seconds_since_clock_save = CLOCK_SAVE_INTERVAL_SECONDS;
        return;
    }
    clock_save_value = google_counter;
    /* NRF_ERROR_BUSY etc. are ignored: the value is saved again next time */
    sd_flash_write((uint32_t *)&clock_store[free_index], &clock_save_value, 1);
}

static void advertise_current_network(void)
{
#ifdef FMH_NRF52810
    stopAdvertisement();
#else
    sd_ble_gap_adv_stop();
#endif

    if (current_network == NETWORK_GOOGLE)
    {
        setMacAddress(google_addr, true);
        setAdvertisementData(google_adv, google_adv_len);
    }
    else
    {
        setMacAddress(apple_addr, false);
        setAdvertisementData(apple_adv, apple_adv_len);
    }

    if (current_network == NETWORK_GOOGLE)
    {
        startAdvertisement(google_interval_ms);
    }
    else
    {
        startAdvertisement(apple_interval_ms);
    }
}

/* Timer interrupt: only counts, the work is done in the main loop */
static void tick_handler(void *p_context)
{
    google_counter += tick_seconds;
    pending_tick = true;
}

static void process_tick(void)
{
    bool changed = false;

    seconds_since_key_change += tick_seconds;
    seconds_since_battery_update += tick_seconds;
    seconds_since_clock_save += tick_seconds;

    if (apple_enabled && last_filled_index > 0 && seconds_since_key_change >= key_change_seconds)
    {
        seconds_since_key_change = 0;
        current_index = (current_index + 1) % (last_filled_index + 1);
        prepare_apple_key();
        changed = true;
    }

    if (apple_enabled && seconds_since_battery_update >= BATTERY_UPDATE_INTERVAL_HOURS * 3600)
    {
        seconds_since_battery_update = 0;
        refreshBatteryLevel();
        updateBatteryLevel(apple_adv);
        changed = true;
    }

    if (google_rolling)
    {
        if (update_rolling_eid())
        {
            changed = true;
        }
        if (seconds_since_clock_save >= CLOCK_SAVE_INTERVAL_SECONDS)
        {
            seconds_since_clock_save = 0;
            save_counter();
        }
    }

    if (apple_enabled && google_enabled)
    {
        current_network = current_network == NETWORK_APPLE ? NETWORK_GOOGLE : NETWORK_APPLE;
        changed = true;
    }

    if (changed)
    {
        advertise_current_network();
    }
}

int main(void)
{
    uint32_t interval_minutes;

    apple_enabled = !apple_key_is_placeholder();
    google_rolling = (fmh_config[CFG_FLAGS] & CFG_FLAG_GOOGLE_ROLLING) != 0;
    google_enabled = google_rolling || !google_eid_is_placeholder();
    google_interval_ms = cfg_limited(CFG_GOOGLE_INTERVAL, apple_enabled ? DEFAULT_INTERVAL_DUAL_MS : DEFAULT_GOOGLE_INTERVAL_MS,
                                     MIN_ADV_INTERVAL_MS, MAX_ADV_INTERVAL_MS);
    apple_interval_ms = cfg_limited(CFG_APPLE_INTERVAL, google_enabled ? DEFAULT_INTERVAL_DUAL_MS : DEFAULT_APPLE_INTERVAL_MS,
                                    MIN_ADV_INTERVAL_MS, MAX_ADV_INTERVAL_MS);

    if (apple_enabled)
    {
        for (int i = MAX_KEYS - 1; i >= 0; i--)
        {
            if (!key_is_empty(i))
            {
                last_filled_index = i;
                break;
            }
        }
        apple_enabled = last_filled_index >= 0;
        interval_minutes = cfg_u16(CFG_APPLE_KEY_CHANGE);
        if (interval_minutes > 0)
        {
            key_change_seconds = interval_minutes * 60;
        }
    }

    init_ble();

    if (!apple_enabled && !google_enabled)
    {
        /* Nothing patched: stay silent */
        while (1)
        {
            power_manage();
        }
    }

    if (apple_enabled)
    {
        refreshBatteryLevel();
        prepare_apple_key();
    }
    if (google_rolling)
    {
        uint32_t saved = load_saved_counter();
        uint32_t flashed = cfg_u32(CFG_GOOGLE_COUNTER);
        for (int i = 0; i < FMDN_EIK_LENGTH; i++)
        {
            google_eik[i] = fmh_config[CFG_GOOGLE_EIK + i];
        }
        /* After a reset the clock continues from the last saved value */
        google_counter = saved > flashed ? saved : flashed;
        update_rolling_eid();
    }
    else if (google_enabled)
    {
        uint8_t eid[FINDHUB_EID_LENGTH];
        for (int i = 0; i < FINDHUB_EID_LENGTH; i++)
        {
            eid[i] = google_eid[i];
        }
        prepare_google_eid(eid);
    }
    current_network = apple_enabled ? NETWORK_APPLE : NETWORK_GOOGLE;
    advertise_current_network();

    /*
     * One short periodic timer drives everything. app_timer only handles timeouts up to
     * 2^24 ticks (512 s at prescaler 0), longer intervals are counted in software.
     * Google static only: the advertisement never changes, no timer needed at all.
     */
    if (apple_enabled || google_rolling)
    {
        tick_seconds = (apple_enabled && google_enabled)
                           ? cfg_limited(CFG_NETWORK_SWITCH, DEFAULT_NETWORK_SWITCH_SECONDS, MIN_NETWORK_SWITCH_SECONDS, MAX_NETWORK_SWITCH_SECONDS)
                           : IDLE_TICK_INTERVAL_SECONDS;

#ifdef FMH_NRF52810
        tick_timer_start(tick_seconds, tick_handler);
#else
        uint32_t err_code;
        APP_TIMER_INIT(APP_TIMER_PRESCALER, APP_TIMER_OP_QUEUE_SIZE, NULL);
        err_code = app_timer_create(&m_tick_timer_id, APP_TIMER_MODE_REPEATED, tick_handler);
        APP_ERROR_CHECK(err_code);
        err_code = app_timer_start(m_tick_timer_id, APP_TIMER_TICKS(tick_seconds * 1000, APP_TIMER_PRESCALER), NULL);
        APP_ERROR_CHECK(err_code);
#endif
    }

    while (1)
    {
        power_manage();
        if (pending_tick)
        {
            pending_tick = false;
            process_tick();
        }
    }
}
