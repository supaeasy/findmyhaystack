# Frequently asked questions

### Google Find Hub

#### The app says "Google Find Hub is not set up"

The endpoint did not find `google_secrets.json` in its data folder. [Log in to Google](README.md#3-log-in-to-google) on a desktop
computer with Chrome, copy the file to the endpoint and restart the container. **Settings → Test connection** in the app shows the account once it works.

#### My Google tag never gets a location

- Check with *nRF Connect* that the tag sends the Google service `0xFEAA` (see [firmware README](firmware/nrf5x/README.md)).
- The endpoint must have been running since you created the tag: it announces DIY tags to Google and renews this every
  12 hours. After a long downtime the first reports can take a while.
- On Android, *Find your offline devices* must not be set to *Off* or *Without network*. With *high-traffic areas only*,
  Google only reports a tag when several phones see it.
- `docker logs findmyhaystack` shows errors of the Google requests.

#### A Bluetooth scanner sees my tag only every 10 seconds

That is normal for a tag with both networks: it sends for Google for 10 seconds, then for Apple for 10 seconds, and so on. The intervals
in the Studio apply while it is that network's turn. You can change the 10 seconds there too (*Switch networks every*). All of these
settings only take effect after you flash the tag again.

#### Can I change the settings of a tag without adding it to the app again?

Yes. Change them in the Studio and flash the tag again, see [studio/README.md](studio/README.md#how-a-tag-is-set-up).

#### Which Apple login should I use, CoreADI or Anisette?

Apple only answers requests that look like they come from an Apple device. There are two ways to get there:

- **CoreADI** (new logins, experimental): the endpoint runs Apple's own macOS library in an emulator. No extra server is needed. Log in with
  `docker exec -it findmyhaystack python endpoint/apple_login.py`; the login is stored in `auth_adi.json`.
- **Anisette** (existing logins): a separate [Anisette server](https://github.com/Dadoum/anisette-v3-server) provides the data.
  An existing `auth.json` keeps working. New logins of this kind have been refused by Apple since about September 2026
  (HTTP 503, error -80045), so **keep a backup of your `auth.json`**.

The two logins cannot be converted into each other. If both exist, the endpoint uses CoreADI; set `apple_auth=anisette` in
`config.ini` and restart to use the old one. With Anisette, start its server in the same Docker network as the endpoint:

```bash
docker network create fmh-network
docker run -d --restart always --name anisette -p 6969:6969 --volume anisette-v3_data:/home/Alcoholic/.config/anisette-v3 --network fmh-network dadoum/anisette-v3-server
docker network connect fmh-network findmyhaystack
docker restart findmyhaystack
```

The CoreADI login only works together with the folder `macos-adi` next to it, the identity of the emulated Mac. Back up both.

#### Where does the CoreADI library come from?

Apple does not allow passing it on, so it is not part of the Docker image. `apple_login.py` downloads iTunes 12.8.3 for macOS from
Apple (292 MB, needs about 1 GB of free space for a moment), checks it and stores the library as `CoreADI.x86_64` in the data
folder. If the endpoint cannot reach the internet for that, run `endpoint/external/os-findmy-e/tools/fetch_mac_coreadi.py` on another
Linux computer (needs `curl` and `7z`) and copy the `CoreADI.x86_64` it creates into the data folder.

#### Can I use Google without Apple?

Yes. Set `apple_enabled=false` in the `[Settings]` section of `config.ini` and restart. No Anisette server and no Apple ID
are needed then. In the app, use **+ → Link Google tracker** or create tags with only the Google part.

#### Can I see my phones and commercial trackers?

The link page lists all trackers of your Google account (Android phones are hidden on purpose, use Google's own app for
them). Third-party Find Hub trackers can be linked and located like DIY tags.

#### Where is my Google data stored?

`google_secrets.json` (login tokens and keys, **treat it like a password**) and `google_history.json` (the locations the
endpoint has seen, kept for `history_days`) are stored in the data volume of the endpoint. Nothing is sent anywhere else
than to Google. The README shows [all stored data and logins](README.md#your-data-and-logins).

### Endpoint

#### Where and what data is stored on the host?

During the installation, a Docker volume (*fmh_data*) is created, which is located in the default folder. This is
normally under `/var/lib/docker/volumes/fmh_data/_data`, but you can check, if your location is different, with:

```bash
docker inspect findmyhaystack | grep fmh_data
```

Check out the *Source*-key. The folder is typically protected and can only be accessed and modified by the root user.

In the folder you'll find the configuration (config.ini), the Apple login (auth_adi.json and macos-adi, or
auth.json), if there already is one. Your certificate for SSL (certificate.pem) belongs here, too.

#### How can I see the logs?

You can check out the logs with:

```bash
docker logs -f findmyhaystack
```

or restart docker in interactive mode:

```bash
docker stop findmyhaystack
docker start -ai findmyhaystack
```

#### What is the config.ini used for?

This is where specific settings can be configured, for example, if another/existing Anisette server is to be used or if
you want to provide a username and password. Normally, no adjustments should be necessary here.

#### Error during registration/ problems with registration

During the registration, an error occurs, for example:

```text
It seems your account score is not high enough. Log in to https://appleid.apple.com/ and add your credit card (nothing will be charged) or additional data to increase it.
```

This can happen with new accounts that have not provided any data and/or devices. A solution might be to add a payment
method (i.e. credit card), register your account with a real Apple device and/or add some more data to the account
at [Apple](https://appleid.apple.com/).

There are indications that accounts newly registered
through [Apple Music](https://play.google.com/store/apps/details?id=com.apple.android.music) do not have this issue.

Unfortunately, there is no general solution as Apple changes the mechanism. After the data has been added, the
registration can be repeated:

```bash
docker exec -it findmyhaystack python endpoint/apple_login.py
```

If you have problems with not receiving an SMS code, you can log in to
your [Apple account](https://account.apple.com/account/manage/section/devices) and remove all unnecessary devices (a new
device is created each time you try to log in). If there are too many devices here, the login will no longer work.

As a further alternative to logging in via FindMyHaystack, you can also try logging in via [FindMy](https://github.com/biemster/FindMy). This also generates
an auth.json that is compatible with FindMyHaystack. You can then place this in the [Docker folder](#where-and-what-data-is-stored-on-the-host) and restart
findmyhaystack. If everything has worked, the registration will be skipped.

#### How can I secure the endpoint?

The endpoint can and should be secured, especially if it is exposed to the internet. This authentication can be
configured in the config.ini file (using the keys `endpoint_user` and `endpoint_pass`). After restarting the container,
the log output should indicate a successful authentication.

The data must, of course, also be entered into the configuration of the frontend.

#### How can I host my own web-frontend?

You shouldn't do that because there's no reason for it. It's better to use the web frontend
on [Github](https://supaeasy.github.io/findmyhaystack/).
The frontend is always up to date and runs stable. Security concerns regarding data are also not an issue here because
GitHub only delivers the empty page. All data such as location, keys, request frequency, etc. are not transmitted to
GitHub. All communication then occurs only between your system (browser) and the endpoint. Theoretically, after the page
has been loaded, GitHub could be blocked in the firewall, and the application would still work.

The front end can be downloaded separately from
the [build artefacts](https://github.com/supaeasy/findmyhaystack/actions/workflows/build.yaml). However, I do not
provide any support for this, as it does not run without adjustments (at least the base-href probably needs to be
adjusted) and every setup is different.

#### How do I update the Docker container

A restart does not update the endpoint; each version is a new image. With Compose, run this in the folder of `compose.yaml`
(in Portainer: *Update the stack* with *Re-pull image*):

```bash
docker compose pull && docker compose up -d
```

Without Compose, replace the container:

```bash
docker pull ghcr.io/supaeasy/findmyhaystack:latest
docker rm -f findmyhaystack
docker run -d --restart unless-stopped --name findmyhaystack -p 6176:6176 --volume fmh_data:/app/endpoint/data ghcr.io/supaeasy/findmyhaystack:latest
```

If you use an Anisette server, also run `docker network connect fmh-network findmyhaystack` and `docker restart findmyhaystack`.

Logins, settings and history are in the data volume and stay.

#### Restart the registration/change account

Log in again with `--replace`. The old login stays in place until the new one has succeeded:

```bash
docker exec -it findmyhaystack python endpoint/apple_login.py --replace
```

Do not delete an `auth.json` before that, it probably cannot be created again (see
[above](#which-apple-login-should-i-use-coreadi-or-anisette)).

#### How can I reset everything and start over? How can i completely uninstall FindMyHaystack?

You can start completely from scratch by deleting the container and the data. After that, you can begin the guide from
the beginning:

```bash
docker rm -f findmyhaystack
docker rmi ghcr.io/supaeasy/findmyhaystack
docker volume rm fmh_data
docker rm -f anisette
docker rmi dadoum/anisette-v3-server
docker volume rm anisette-v3_data
docker volume prune
docker network rm fmh-network
docker network prune
```

#### How can I access a running container with a shell

You can always access the shell of the container with:

```bash
docker exec -it  findmyhaystack /bin/bash -c "export TERM=xterm; exec bash"
```

#### How can I use SSL if the endpoint runs on another machine than the UI?

If you want to use FindMyHaystack not on the same machine your browser is running or you want to use SSL, some extra
steps are needed. You need a certificate, called certificate.pem in the data folder of the endpoint. This creates a
self-signed one that is valid for 10 years:

```bash
docker exec findmyhaystack openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=findmyhaystack" \
  -keyout endpoint/data/privkey.pem -out endpoint/data/certificate.pem
docker restart findmyhaystack
```

Did you use the file rename_me.pem of a version before 1.4.2? Then replace it this way: its private key is public.

If you used a self signed certificate go to your client where you want to run FindMyHaystack and point your browser to
your endpoint (i.e. <https://myserver:6176>). You should see something like that:
![Certificate error](images/firefox_cert.png)

Go to 'Advanced' and 'Accept the Risk and continue'. You should see a directory listing now. Use FindMyHaystack now
normally, but change the endpoint server setting, according to your needs. Use now https instead!

#### How can I use my own certificate with private and public key (i.e. [Let's Encrypt](https://letsencrypt.org/) )

The certificate is created according to the current instructions from Let's Encrypt and then symbolically linked in the
container. If there is a file alongside certificate.pem (public key) called privkey.pem (private key), they will be
used. The two files will be linked like that (Check out the folder and file-names)

```bash
sudo ln -s <path_to_private_key> /var/lib/docker/volumes/fmh_data/_data/privkey.pem 
sudo ln -s <path_to_public_key> /var/lib/docker/volumes/fmh_data/_data/certificate.pem
```

#### Why am I not notified when I leave a tag behind?

Open the tag → **Edit**: under *Notify when left behind* the app shows when the phone last
heard the tag. Keep the tag next to the phone for a minute and check these points:

- **The tag is never noticed.** ESP32 tags wake up only once a minute for a moment, which the phone almost always misses; use
  nRF51/nRF52. Bought Google trackers cannot be recognized either, only DIY tags. Google tags need endpoint v0.5.0 or newer.
- **The notification comes late or not at all.** The tag has to be with you for about five minutes or 120 m first, and you have
  to be more than 120 m away from it. There is no notification at the places in *Places and permissions*, or while
  Bluetooth or location is off.
- **It stops after a while.** Some manufacturers stop apps in the background. Take the app out of the battery optimization, and
  allow *Location all the time* so that the app goes on by itself after a restart of the phone.
- **Tags with rolling Google IDs.** The phone knows their IDs for 30 days. Open the app now and then so it can fetch new ones;
  the permanent notification tells you when that is due.

The phone listens and compares by itself. Neither your position nor the tags it hears are sent anywhere.
