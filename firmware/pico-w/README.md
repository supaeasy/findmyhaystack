# Raspberry Pi Pico W and Pico 2 W firmware

Experimental Rust port for RP2040 and RP2350 wireless boards. Supports static and rolling dual-network tags provisioned from FindMyHaystack Studio on Windows. The default build is a local BLE test. Use the provisioning instructions below for a registered tag. Studio has no native Pico flashing target yet.

Tested on a Pico W with Apple and Google reports and one observed rotation per network. Pico 2 W has been cross-compiled and needs hardware testing. Only use tags on your own items.

## Test firmware

One Rust application for Pico W and Pico 2 W. The CYW43439 broadcasts a non-connectable 31-byte test packet every 250 ms nominally. Every five seconds the application disables advertising, sets the next random address and payload, then enables advertising again. The LED tracks acknowledged commands. This is a local radio experiment with fixed public test values. No accounts, location collection, Apple Find My or Google Find Hub packets are involved.

## Bench test

Back up existing board software first. Flashing overwrites firmware. Hold BOOTSEL while plugging in a board with a USB data cable, release it when the drive appears and copy the matching UF2 from dist. The board reboots. Repeat for the other board.

| Board | File | LED on | LED off |
|---|---|---|---|
| Pico W | pico-w.uf2 | Pico1W-A / C2:50:43:54:01:41 | Pico1W-B / C2:50:43:54:01:42 |
| Pico 2 W | pico-2-w.uf2 | Pico2W-A / C2:50:43:54:02:41 | Pico2W-B / C2:50:43:54:02:42 |

Use a BLE scanner such as nRF Connect on Android. Include non-connectable devices and allow repeated reports. Filter by Pico and watch last-seen timestamps for at least 30 seconds. Cached names can remain visible when inactive. Each board should alternate A and B independently. In manufacturer data after FF FF, look for board 01/02, slot 41/42, then a little-endian 16-bit counter that advances every A/B pair. A successful test shows both addresses receiving fresh packets on successive turns for each board.

Rapid blinking indicates an HCI command failed or timed out. A permanently dark LED can indicate an earlier initialization failure. Power cycle and check the board image. LED activity alone cannot confirm reception.

## Rebuild on Windows

Install PowerShell 7.3+ and stable Rust with the MSVC build tools, then run in PowerShell from this folder.

~~~powershell
rustup target add thumbv6m-none-eabi thumbv8m.main-none-eabihf
rustup component add llvm-tools
./build.ps1
~~~

The script runs host tests, builds both targets, checks reset vectors and verifies the UF2 payloads against the flat binaries. The build uses Embassy, cyw43 and bt-hci directly. The onboard radio requires vendor firmware supplied by cyw43-firmware via Cargo. Check the CYW43 vendor firmware redistribution terms before sharing generic binaries. Keep personalized images private.

## FindMyHaystack static dual mode

Use PowerShell 7.2+ and a separate Studio tag for each board. The default build above remains the local BLE test. With Docker Desktop running, run ./check.ps1 to exercise both dual builds with synthetic data. Never flash the fixture images in target/fixture-only.

1. In [FindMyHaystack Studio](https://github.com/supaeasy/findmyhaystack/releases/latest), sign into Google locally. Create a new tag named ExampleStatic with Apple and Google enabled and rolling disabled for both. Select an available static-capable template such as ESP32 for key creation only. Skip Studio flashing. The Pico uses its own firmware.
2. Keep the Studio database in its default location. Back it up securely. It includes private keys. The builder reads the selected tag locally and embeds only its 28-byte Apple public key and 20-byte Google EID.
3. Run the following for a Pico W. For Pico 2 W use -Device pico-2-w and its own tag name.

~~~powershell
./build.ps1 -Device pico-w -Tag ExampleStatic
~~~

4. After a successful build, flash target/provisioned/pico-w.uf2 via BOOTSEL. Keep provisioned images private. These identifiers are fixed and linkable by nearby observers. Use only for your own gear in controlled tests. Static mode has no key rotation. Neither mode implements commercial accessory pairing or sound alerts.
5. Scan for Apple manufacturer data (0x004C, type 0x12) while the LED is on and Google service data (0xFEAA, type 0x41) while off. Each slot lasts ten seconds with nominal one-second advertising. No local names are sent.
6. Follow [upstream setup](https://github.com/supaeasy/findmyhaystack#setup) to configure the Docker endpoint with Apple and Google, export the Studio app file and import it into FindMyHaystack. Check for fresh reports separately with the Apple and Google filters. Seeing BLE packets alone cannot establish network acceptance.

Reference firmware [revision ef6afdd](https://github.com/supaeasy/findmyhaystack/tree/ef6afdd0f31057c6526eae9dfba2b641ea084b92/firmware/nrf5x), openhaystack.c and findhub.c. Apple state and hint and Google hashed flags are zero. Battery telemetry is not implemented.

## Rolling tags

The existing ExampleStatic registration is static. Keep it for rollback. Create a separate Studio tag (for example ExampleRolling), selecting an nRF52 template to enable rolling Google registration. Turn on both networks and both rolling options. Studio must register the new tag with Google. Skip Studio flashing. Save its app JSON privately and import it into the local web app. Never share the JSON, Studio database or personalized UF2. The endpoint must keep announcing future IDs, so leave Docker running.

Use PowerShell 7.3+ and Docker Desktop. Run from the project directory.

~~~powershell
./check.ps1
./build.ps1 -Device pico-w -Tag ExampleRolling
~~~

Flash the freshly built target/provisioned/rolling/pico-w.uf2 via BOOTSEL promptly. For a Pico 2 W use pico-2-w and a separate Studio tag. Always check that the build succeeded before copying. The fixture-only directory contains synthetic images for tests only.

The builder selects static, rolling or mixed mode from Studio. Apple cycles through the provided public keys at the configured minute interval. A finite Apple set repeats. Google uses a different EID for each 1024-second window since pairing. The build runs the endpoint generator in an isolated, network-disabled Docker container with the EIK on standard input. Only advertising material goes into firmware. Anyone with the firmware can link the included identities. The default 730-day table fits both boards. Use -ScheduleDays 30 for a shorter schedule. Rebuild from the same Studio entry before expiry. After expiry Google advertising stops and Apple continues.

The firmware checks time when each ten-second advertising slot begins. It checkpoints uptime about every five minutes across two flash sectors. Abrupt shutdown loses up to one checkpoint plus time unplugged. Rebuild and reflash to resync after long outages, repeated power cycling or drift. Reusing an old UF2 resets the clock to its original build time. Check for changing BLE addresses across the configured Apple interval and two Google windows, then confirm a fresh report for each network. The tag has no GPS. A successful refresh may return the same last sighting.


## Fixed power and rotation checks

For a continuously powered board run the build with the extra switch and flash the new image promptly.

~~~powershell
./build.ps1 -Device pico-w -Tag ExampleRolling -FixedPower
# Flash target/provisioned/rolling/fixed-power/pico-w.uf2
./tools/WatchRolling.ps1 -Device pico-w -FixedPower -Seconds 1100
~~~

Fixed power requests the 20 ms BLE minimum with 500 ms per network. A controller that rejects this rate gets 100 ms with 1 second per network. The LED is on during Apple slots. The normal profile remains available without -FixedPower. Advertising more frequently increases power consumption and does not control network report intervals.

WatchRolling uses the selected build's local .bin schedule. It prints only exact address and payload matches. Slot numbers start at 1. A short check can miss a packet or a change. The scan ends early after seeing both identities change. Windows filtering, event batching and radio scheduling mean the reported packet gaps are not calibrated interval measurements.
