# FindMyHaystack

[![Latest release](https://img.shields.io/github/v/release/supaeasy/findmyhaystack)](https://github.com/supaeasy/findmyhaystack/releases/latest)
[![Build](https://github.com/supaeasy/findmyhaystack/actions/workflows/build.yaml/badge.svg)](https://github.com/supaeasy/findmyhaystack/actions/workflows/build.yaml)
[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](https://www.gnu.org/licenses/agpl-3.0)

Build your own Bluetooth tags and locate them through **Apple Find My** and **Google Find Hub** at the same time, in one app,
on your own server, without a Mac or an iPhone.

<p>
<img src="images/app_map.jpg" width="240" alt="Map with four tags and the tag list" />
<img src="images/app_tag.jpg" width="240" alt="One tag with its address, network filter and actions" />
<img src="images/app_history.jpg" width="240" alt="Location history of a tag for the last 7 days" />
</p>

A tag is a cheap Bluetooth beacon for a few euros with the FindMyHaystack firmware. It sends to both networks in turn, so iPhones
**and** Android phones that happen to pass by report where it is. Only you can read these reports.

**Contents:**
[What you get](#what-you-get) ·
[The app](#the-app) ·
[Left-behind notifications](#left-behind-notifications) ·
[FindMyHaystack Studio](#findmyhaystack-studio) ·
[How it works](#how-it-works) ·
[Setup](#setup) ·
[Flashing jigs](#flashing-jigs) ·
[Your data and logins](#your-data-and-logins) ·
[Good to know](#good-to-know) ·
[Updating](#updating) ·
[FAQ](FAQ.md)

## What you get

| Part | What it is for |
|---|---|
| **App** (Android, and as a web page) | shows your tags on the map, their history, and tells you when you leave one behind |
| **Endpoint** (Docker) | your own small server; it holds the logins and asks Apple and Google for locations |
| **FindMyHaystack Studio** (Windows; macOS and Linux from source) | creates and flashes tags without a command line |
| **Firmware** (nRF51, nRF52, ESP32) | makes a cheap beacon send to Apple, Google or both |
| **Flashing jigs** (3D print) | connect three common beacons to the programmer without soldering |

FindMyHaystack is based on [Macless Haystack](https://github.com/dchristl/macless-haystack) and adds Google's Find Hub network
(the idea came up in [macless-haystack#83](https://github.com/dchristl/macless-haystack/issues/83)). You can also use only one of the two networks,
link trackers you already have in your Google account, or keep using plain OpenHaystack tags.

## The app

- **All tags on one map**, with address and age of the last location. Each tag shows which networks know it.
- **All / Apple / Google**: one switch for the locations of both networks together or of one alone, in the list, for a tag and in its history.
- **History of up to 30 days** as points and as a path. The app and the endpoint collect it, because Apple keeps
  reports for only 7 days and Google returns only the latest ones.
- **Directions** to a tag in your maps app.
- **Left-behind notifications** for the tags you choose, see [below](#left-behind-notifications).
- **Your look**: 40 icons, free colors, light and dark app theme, and a separate day and night switch for the map.
- **Create, import, export**: create tags for one or both networks, link a tracker from your Google account, import the file of
  the Studio or an OpenHaystack key, and export your tags as a backup.

<p>
<img src="images/app_new.jpg" width="200" alt="New tag: icon and networks" />
<img src="images/app_keys.jpg" width="200" alt="The keys to flash and the matching command" />
<img src="images/app_edit.jpg" width="200" alt="Edit a tag: name, left-behind switch, color and icon" />
<img src="images/app_settings.jpg" width="200" alt="Settings with the endpoint and the Google account" />
</p>

There is no iOS app. On an iPhone or a computer, use the [web version](https://supaeasy.github.io/findmyhaystack/); it can do
everything except left-behind notifications and addresses.

## Left-behind notifications

The Android app tells you when you walk away without your backpack, for tags in the Apple and in the Google network.

<p>
<img src="images/app_left_behind.jpg" width="240" alt="Notification: the backpack was left behind" />
<img src="images/app_places.jpg" width="240" alt="Places without notifications, and the permissions" />
</p>

- **Switch it on for each tag**: open the tag → **Edit → Notify when left behind**.
- The phone listens for the tag by Bluetooth, also while the app is closed. You are told **about two to four minutes** after
  you leave, once you are some 120 m away. It takes that long because bags and walls can cover the signal for a moment.
- The tag must have been with you before, for about five minutes or 120 m. So you are not told about a parked bike you walk past.
- **Places without notifications**: add your home and your office under *Places and permissions*. *Never here* in a notification adds a
  place right away, *Show place* opens it on the map.
- **It stays on your phone.** Neither your position nor the tags the phone hears are sent anywhere.

It works with nRF51 and nRF52 tags. ESP32 tags send too rarely, and bought Google trackers cannot be recognized. If no
notification comes, see the [FAQ](FAQ.md#why-am-i-not-notified-when-i-leave-a-tag-behind).

### Tell other apps

With **Edit → Tell other apps** a tag can start automations on the phone, for example in MacroDroid or Tasker: the scooter is
nearby, so start the navigation app. The app then sends a broadcast when the tag comes near or is gone:

| Action | When | Extra `name` |
| --- | --- | --- |
| `de.supaeasy.findmyhaystack.TAG_NEARBY` | the phone hears the tag | name of the tag |
| `de.supaeasy.findmyhaystack.TAG_GONE` | not heard for two minutes, or Bluetooth is off | name of the tag |

In MacroDroid this is the trigger *Intent Received*. The switch is off by default, because every app on the phone can receive the
broadcast. It works without *Notify when left behind*, and needs the same permissions and tags.

## FindMyHaystack Studio

The desktop app sets up a tag in three steps: **New Tag → Flash → Add to the app**.

<p>
<img src="images/studio_new.jpg" width="410" alt="New tag with rolling keys for Apple and Google" />
<img src="images/studio_flash.jpg" width="410" alt="Battery estimate, wiring and the flashed tag" />
</p>

- Creates the Apple keys and registers the tag in your Google account.
- Flashes nRF51 and nRF52 with an **ST-Link V2** and ESP32 over USB. Firmware and flashing tools are included.
- **Rolling keys** (optional): the tag keeps changing its identity, like a commercial tracker, so that others cannot easily recognize it.
- Sets how often the tag sends for each network and how often it switches between them, and estimates how long the battery lasts with that.
- Writes the import file for the app and the Google login file for your endpoint.

Download `FindMyHaystackStudio.exe` from the [latest release](https://github.com/supaeasy/findmyhaystack/releases/latest). More in
[studio/README.md](studio/README.md).

## How it works

```mermaid
flowchart TD
    T["<b>Your tag</b><br/>nRF51 / nRF52 / ESP32"]
    T -- "Apple key" --> I["iPhones nearby"] --> A["Apple Find My"]
    T -- "Google ID" --> P["Android phones nearby"] --> G["Google Find Hub"]
    A -- "Apple login" --> E["<b>Your endpoint</b><br/>Docker, on your server"]
    G -- "Google login" --> E
    E --> App["<b>Your app</b><br/>map, history, notifications"]
```

1. The tag broadcasts a public key by Bluetooth. It has no GPS and no internet connection.
2. Phones nearby encrypt their own position for this key and send it to Apple or Google. Their owners do not notice, and the report is anonymous.
3. Your endpoint fetches the encrypted reports with your login.
4. They are decrypted with your keys: Apple reports in the app, Google reports on your endpoint.

| | Apple Find My | Google Find Hub |
|---|---|---|
| Keys | created in the app or the Studio; the endpoint never sees the private keys | the tag is registered in your Google account; the endpoint decrypts with the keys of your account |
| Login on the endpoint | Apple ID with two-factor authentication | once in Chrome on a desktop computer, with the Studio or `google_setup.py` |
| History | Apple keeps 7 days; the app stores what it has loaded for 30 days | Google returns only the latest positions; the endpoint collects them for 30 days |

## Setup

### What you need

- A computer that is always on and runs **[Docker](https://www.docker.com/)**: a NAS, a Raspberry Pi (64 bit) or a server.
- **For Apple**: an Apple ID with two-factor authentication (code on an Apple device or by SMS). Consider a separate Apple ID for this.
- **For Google**: a Google account with at least one Android device that has a screen lock and [Find Hub](https://support.google.com/android/answer/3265955)
  enabled, and **Google Chrome** on a desktop computer for the one-time login.
- **For a tag**: a beacon with nRF51822 or nRF52810 (both tested), nRF52832 or an ESP32, and an **ST-Link V2** for the nRF ones.

> [!TIP]
> On your Android devices, set *Find Hub → Find your offline devices* to **With network in all areas**. Otherwise Google
> reports a tag only in busy places where several phones see it.

### 1. Start the endpoint

Create a folder with this `compose.yaml`. In Portainer, paste it as a new stack.

```yaml
services:
  findmyhaystack:
    image: ghcr.io/supaeasy/findmyhaystack:latest
    container_name: findmyhaystack
    restart: unless-stopped
    ports:
      - "6176:6176"
    volumes:
      - fmh_data:/app/endpoint/data

volumes:
  fmh_data:
    name: fmh_data
```

```bash
docker compose up -d
```

<details><summary>Without Compose</summary>

```bash
docker run -d --restart unless-stopped --name findmyhaystack -p 6176:6176 --volume fmh_data:/app/endpoint/data ghcr.io/supaeasy/findmyhaystack:latest
```

</details>

Open `http://<address of your server>:6176` in a browser. It answers *Nothing to see here*: the endpoint is running.

Everything the endpoint has to keep is in the volume `fmh_data`:

| File | Content |
|---|---|
| `config.ini` | the settings: password, HTTPS, Apple on or off, how long history is kept |
| `auth_adi.json`, `macos-adi/`, `CoreADI.x86_64` | the Apple login, the identity of the emulated Mac and Apple's library |
| `auth.json` | an older Apple login through Anisette, if you have one |
| `google_secrets.json` | the Google login |
| `google_history.json` | the locations of your Google tags |

If you use a folder of your server instead of a volume (a *bind mount*), it starts empty. Put
[`config.ini`](endpoint/data/config.ini) into it if you want to change settings.

### 2. Log in to Apple

*Only Google? Set `apple_enabled=false` in `config.ini`, restart the container and go to step 3.*

```bash
docker exec -it findmyhaystack python endpoint/apple_login.py
```

In Portainer, open the console of the container and run the part that starts with `python`. The command asks for your Apple ID, the
password and the code, and the endpoint uses the login without a restart.

The first time, it offers to download Apple's CoreADI library. It may not be shipped with the endpoint, so the endpoint takes it out of
the iTunes installer (292 MB) from Apple's server.

> [!NOTE]
> This login is still **experimental**: it works, but it is not known yet how long it lasts. Do you already have an `auth.json` from
> Macless Haystack? Put it into the data folder and it keeps working with its Anisette server, see the
> [FAQ](FAQ.md#which-apple-login-should-i-use-coreadi-or-anisette). A data folder of Macless Haystack 3 should work as well.

### 3. Log in to Google

Google's login needs a real Chrome, so it runs on your desktop computer and not in the container.
**The login closes all running Chrome windows**, so save your work there first.

<img src="images/studio_google.jpg" width="560" alt="Google account in the Studio, with the login file for the endpoint" />

1. Open [FindMyHaystack Studio](#findmyhaystack-studio) → **Google account → Sign in with Google**.
2. Chrome opens twice: first for your Google account, then for the screen lock PIN of one of your Android devices. The PIN unlocks the
   keys that encrypt your locations.
3. Click **Save…** next to *Login for the endpoint* and copy the file to the endpoint:

   ```bash
   docker cp google_secrets.json findmyhaystack:/app/endpoint/data/google_secrets.json
   docker restart findmyhaystack
   ```

4. Delete the saved copy afterwards. `google_secrets.json` is as sensitive as the password of your Google account.

<details><summary>Without the Studio (Python 3, any system)</summary>

```bash
git clone https://github.com/supaeasy/findmyhaystack.git
cd findmyhaystack
pip install -r endpoint/requirements-google-setup.txt
python endpoint/google_setup.py
```

The login is stored in `endpoint/data/google_secrets.json`. Copy it to the endpoint as above.

</details>

### 4. Protect the endpoint

Without a password, everyone who can reach the endpoint can see the locations of your Google tags, and a web version that you host yourself
cannot use it. Set one in `config.ini`:

```ini
endpoint_user=me
endpoint_pass=a-long-password
```

```bash
docker cp findmyhaystack:/app/endpoint/data/config.ini .
# edit the file, then:
docker cp config.ini findmyhaystack:/app/endpoint/data/config.ini
docker restart findmyhaystack
```

To reach it on the go, use a VPN (for example WireGuard or Tailscale) or a reverse proxy with HTTPS. **Never put port 6176 on the internet
without a password and HTTPS.** More in the [FAQ](FAQ.md#how-can-i-secure-the-endpoint).

### 5. Connect the app

- **Android**: install `findmyhaystack.apk` from the [latest release](https://github.com/supaeasy/findmyhaystack/releases/latest).
- **Web**: open [supaeasy.github.io/findmyhaystack](https://supaeasy.github.io/findmyhaystack/), or host `webapplication.zip` yourself. The browser
  needs HTTPS on the endpoint unless it runs on the same computer, see the [FAQ](FAQ.md#how-can-i-use-ssl-if-the-endpoint-runs-on-another-machine-than-the-ui).

Open **Settings**, enter the URL of your endpoint and the user and password from step 4, and tap **Test connection**. The Google
account appears below it once step 3 is done.

### 6. Create and flash a tag

**With the Studio (recommended):**

1. **New Tag**: choose name, hardware and networks, and rolling keys if you like.
2. **Flash**: take the battery out, connect the tag to the ST-Link (SWDIO, SWCLK, GND, 3.3 V), then *Check connection* and *Flash Tag*. The Studio
   shows where the pins are. For three common beacons there is a [jig](#flashing-jigs), so you do not have to solder.
3. **Add to the app**: save the file, copy it to your phone and open it in the app with **+ → From JSON file**. Delete the copies afterwards,
   they contain the private keys of the tag.

<details><summary><b>With the app and the command line</b></summary>

1. In the app tap **+ → New tag**, choose a name and switch on **Google Find Hub** if you want both networks.
2. The next page shows the keys and the matching command. Download `patch_firmware.py` and the firmware from the
   [latest release](https://github.com/supaeasy/findmyhaystack/releases/latest) and run it, for example:

   ```bash
   python patch_firmware.py nrf nrf51_firmware.bin --apple-key <Apple key> --google <Google key>
   ```

3. Flash the result, see [nRF51/nRF52](firmware/nrf5x/README.md) or [ESP32](firmware/ESP32/README.md).

</details>

<details><summary><b>Other ways to add tags</b></summary>

- **Link Google tracker**: a bought Find Hub tracker (for example a Chipolo or Pebblebee), or a DIY tag registered with
  `python endpoint/google_setup.py --register "My tag"`.
- **From JSON file**: the `PREFIX_devices.json` of `generate_keys.py` or a file exported from this app.
- **Apple private key**: an existing OpenHaystack key.
- **Add Google to an Apple tag**: open the tag → **Edit → Add Google Find Hub**, then flash the firmware again with both keys.

</details>

The first location can take from a few minutes to some hours. It needs a phone that passes by.

## Flashing jigs

Three 3D-printable jigs connect common nRF51822 and nRF52810 beacons to the ST-Link. Put the board in with the parts facing down, press it onto the
spring-loaded pins with a finger and click *Flash Tag*: no soldering on the beacon. All of them are printed and tested.

| [YJ-15044](hardware/jig-yj15044/README.md) | [Beacon without case, 25 mm](hardware/jig-nrf51822-beacon/README.md) | [Holyiot 21011](hardware/jig-holyiot-21011/README.md) |
|---|---|---|
| <img src="hardware/jig-yj15044/preview.png" width="260" alt="Jig for the YJ-15044 beacon with four pogo pins" /> | <img src="hardware/jig-nrf51822-beacon/preview.png" width="260" alt="Jig for the 25 mm beacon with four pogo pins" /> | <img src="hardware/jig-holyiot-21011/preview.png" width="260" alt="Jig for the Holyiot 21011 with four pogo pins" /> |
| nRF51822, waterproof, 40.3 mm board | nRF51822, small beacon by Radioland, 25 mm board | nRF52810, waterproof, 27.4 mm board |
| [STL](hardware/jig-yj15044/yj15044_jig.stl) · [OpenSCAD](hardware/jig-yj15044/yj15044_jig.scad) | [STL](hardware/jig-nrf51822-beacon/nrf51822_beacon_jig.stl) · [OpenSCAD](hardware/jig-nrf51822-beacon/nrf51822_beacon_jig.scad) | [STL](hardware/jig-holyiot-21011/holyiot_21011_jig.stl) · [OpenSCAD](hardware/jig-holyiot-21011/holyiot_21011_jig.scad) |

You need one print (with supports for the hollow underside), four P75-B1 pogo pins and four wires per jig. GitHub shows the STL files as 3D models you can turn. Measure your
board before you print; the OpenSCAD files adapt to other sizes.

## Your data and logins

FindMyHaystack has no server of its own, no account, no advertising and no analytics. Your data is in three places, all yours:
your phone, your endpoint and the computer with the Studio.

### What happens to your logins

| | Where you enter it | What is stored | Where |
|---|---|---|---|
| **Apple ID** | in the terminal of your endpoint | **not the password**, only an account number and a token for Find My reports | `auth_adi.json` (or `auth.json`) on the endpoint |
| **Google account** | on Google's own page in Chrome | **neither password nor PIN**, but a token for your account and the keys of your Find Hub devices | `google_secrets.json` on the endpoint and in the folder of the Studio |
| **Endpoint password** | in `config.ini` and in the app | the password in plain text | `config.ini` and the private storage of the app |

- The passwords go only to Apple and Google. You *can* write the Apple ID and its password into `config.ini` (`appleid`, `appleid_pass`), but then they
  stay there in plain text. Better leave these fields empty and type them in.
- The Apple token is only for the Find My service, not for your mail, photos or files. The login can show up as a device in your Apple account.
- **The Google token is more powerful.** Whoever has `google_secrets.json` can act in your Google account and see the locations of your Find Hub
  devices. Treat the file like your password and never send it to anyone.
- The files are not encrypted. Protect the server and its backups accordingly.

### Who sees what

| | Gets |
|---|---|
| **Apple** | your Apple ID and hashed public keys of your tags when the endpoint asks for reports. Reports stay encrypted; only the app has the private keys. |
| **Google** | the tags registered in your account with their names, and when your endpoint asks for them. Reports are encrypted with keys that are protected by the screen lock of your Android device. |
| **Your endpoint** | the hashed keys of your Apple tags with the encrypted reports, and the decrypted locations of your Google tags. It stores the Google ones for `history_days` (30 by default). |
| **OpenStreetMap** | which part of the map you are looking at, like any website with a map |
| **Your phone's address service** (on most phones by Google) | the coordinates of a location, to show an address instead of numbers (Android app only) |
| **GitHub and Google** | that you opened the web version: the page comes from GitHub, parts of the Flutter framework from Google. Your keys and locations go only to your endpoint. |
| **The developers of FindMyHaystack** | nothing |

### What is on your devices

- **Phone**: private keys, tags and history are in the encrypted storage of the app. The endpoint address and password, your places without notifications and the
  Bluetooth IDs of the watched tags are in its normal private storage. In the web version, all of it is in the storage of your browser.
- **Computer with the Studio**: `tags.json` with the private keys of your tags and `google_secrets.json`, in `%APPDATA%\FindMyHaystack Studio`
  ([other systems](studio/README.md#where-are-my-keys)). Both are as sensitive as passwords.
- **Exported files** contain private keys. Anyone who has them can locate the tag.
- The Android app accepts a self-signed certificate the first time it sees your endpoint and from then on only this one. So connect it at home for
  the first time. If the certificate changes, the app stops until you confirm the new one under **Settings → Test connection**.
- The logs of the endpoint (`docker logs`) can contain keys and reports with `loglevel=DEBUG` in `config.ini`, which was the default before version
  1.4.2. Set it to `INFO`, and look through the logs before you post them anywhere.

### Remove everything

1. **Google**: remove the DIY tags in the Find Hub app, then sign out the device that the login created under [Your devices](https://myaccount.google.com/device-activity).
   *Sign out* in the Studio only deletes the local file.
2. **Apple**: remove the device that the login created from the [device list](https://account.apple.com/account/manage/section/devices) of your account, if there is one.
3. **Endpoint**: `docker rm -f findmyhaystack`, then `docker volume rm fmh_data` deletes logins and history.
4. **Phone and computer**: uninstall the app and delete the folder of the Studio.

## Good to know

- **Google needs the endpoint running.** It announces your DIY tags to Google every 12 hours. If it is off for more than about four days, Google
  stops matching reports until it runs again.
- **Refresh Apple tags at least once a week.** Apple deletes reports after 7 days; the app keeps what it has loaded.
- **Fixed or rolling keys.** With fixed keys, anyone who scans for it can recognize the tag again. Rolling keys make that much harder (Google's only on
  nRF). See the [comparison](studio/README.md#fixed-or-rolling-keys).
- **Battery.** With both networks and the default intervals, an nRF51 tag should run for about 5½ years on a CR2477 and about 15 months on a CR2032. This is an
  estimate, not a measurement.
- **Back up** the data folder of the endpoint and export your tags in the app. An old `auth.json` in particular probably cannot be created again.
- The app (`de.supaeasy.findmyhaystack`) can be installed next to Macless Haystack.

## Updating

```bash
docker compose pull && docker compose up -d
```

Logins, settings and history stay in the volume. The app and the Studio do not update themselves: install the new APK over the old one and replace
the EXE, your tags stay. Tags need new firmware only if the [release notes](https://github.com/supaeasy/findmyhaystack/releases) say so.

## FAQ

See [FAQ.md](FAQ.md).

## Credits and licenses

FindMyHaystack is licensed under the [AGPL-3.0](LICENSE). It contains or builds on:

- [Macless Haystack](https://github.com/dchristl/macless-haystack) by dchristl (AGPL-3.0): endpoint, app and firmware this project is based on
- [OpenHaystack](https://github.com/seemoo-lab/openhaystack) by SEEMOO Lab (AGPL-3.0)
- [Biemster's FindMy](https://github.com/biemster/FindMy): Apple report fetching and key generation
- [Positive Security's Find You](https://github.com/positive-security/find-you): ESP32 power optimisations
- [acalatrava's openhaystack-firmware](https://github.com/acalatrava/openhaystack-firmware): nRF5x firmware
- [os-findmy-e](https://github.com/sacca97/os-findmy-e) by sacca (GPL-2.0-only), unchanged in
  [`endpoint/external/os-findmy-e`](endpoint/external/os-findmy-e): emulates Apple's CoreADI; runs as a separate program
- [FindMy.py](https://github.com/malmeloo/FindMy.py) by Mike Almeloo, in the [fork by parawanderer](https://github.com/parawanderer/FindMy.py)
  (MIT), unchanged in [`endpoint/external/FindMy`](endpoint/external/FindMy): used by os-findmy-e for the Apple login
- [GoogleFindMyTools](https://github.com/leonboe1/GoogleFindMyTools) by leonboe1 (GPL-3.0), included in
  [`endpoint/google_findmy`](endpoint/google_findmy) with small changes for headless use (see `UPSTREAM_COMMIT` there)

Maps in the app and in the screenshots: © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors. The screenshots show made-up tags.

## Disclaimer

This repository is for research and education. Use it only for your own belongings and at your own risk; do not track people with it.
Apple, Find My, Google and Find Hub are trademarks of their respective owners; this project is not affiliated with them.
