# Metrotutka

Metrotutka is a live monitor for the Helsinki metro. It shows every train in service: its model (M100/M200/M300), unit numbers, shift number and location.

- `backend/`: a Rust service that reads HSL's public HFP feed and serves live snapshots.
- `app/`: a Flutter app for Android and iOS.
- `docs/CONCEPT.md`: scope, verified data facts and architecture.
- `tools/`: a feed probe and a station-list generator.

No API keys are needed. The HSL feed is public.

## Run locally

Backend (serves on port 8080):

```bash
cd backend && cargo run
```

Android builds need the SDK's NDK and CMake packages for `shared_preferences`. Gradle installs the NDK itself. Install CMake with `sdkmanager "cmake;3.22.1"`.

App on the Android emulator. By default the app connects to the host machine at `10.0.2.2:8080`:

```bash
cd app && flutter run
```

On a real phone, point the app at your computer's LAN address:

```bash
cd app && flutter run --dart-define=BACKEND_URL=http://192.168.1.10:8080
```

## App key and build config

Everything but `/health` needs the app key in the `x-app-key` header, and is
rate limited per client address (`RATE_PER_MINUTE`, default 120; at most
`MAX_LIVE_PER_CLIENT` live connections, default 4). With no `APP_KEY` set the
backend is open, which is only for local development.

The key keeps scanners and casual reuse out. It is not a real secret: anyone
with the APK can extract it. If it leaks, set a new key on the server and give
out a new APK; old APKs stop working.

The app gets the backend address and key at build time from
`app/config.local.json`, which git ignores. Copy `app/config.example.json`:

```bash
openssl rand -hex 32   # a new key: put it in config.local.json and on the server
```

```bash
tools/build_apk.sh            # builds dist/metrotutka-<version>-<build>.apk
tools/build_apk.sh --install  # and installs it on a phone connected by USB
```

The build number is the commit count, so each new APK installs as an update.

### Signing

Release APKs are signed with the release key in `~/.android/metrotutka-release.jks`;
its passwords are in `app/android/key.properties` (git-ignored). Every APK must
be signed with this same key, or phones refuse it as an update. **Back up both
files somewhere safe**: if the key is lost, everyone must uninstall the app
before installing a new version. The GitHub build gets the key from repository
secrets.

### APK on GitHub Releases

Pushes to `main` that touch `app/` run `.github/workflows/app.yml`, which
analyzes and tests the app. Releases come from the `release` branch: a push
there also builds a signed APK and publishes it as the latest release
(`app-<version>-<build>`). Its notes, in Finnish and English, list the changes from
`RELEASE_NOTES.md` (rewrite it before each release; if it is unchanged, the
commit subjects since the previous release are listed instead), then how to
install and update (`tools/release_notes.py`). To ship what is on main:

```bash
git checkout release && git merge --ff-only main && git push origin release && git checkout main
```

Users of an older build see an update notice in the app (the backend checks
GitHub for the latest release every 5 minutes). It needs the repository secrets `APP_KEY`,
`ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD`.

The published APK carries the app key, so anyone can extract it: the key then
no longer keeps anyone out, and the per-address rate limits are the protection.
To change the key, set a new one on the server and in the `APP_KEY` secret;
older APKs stop working.

## Automatic backend updates

Every push to `main` that touches `backend/` runs `.github/workflows/backend.yml`:
it runs the tests, builds the binary on Ubuntu 24.04 and publishes it as the
rolling `backend` release. The server checks that release every 3 minutes
(`deploy/metrotutka-update`, run by `metrotutka-update.timer`), installs a new
build if its checksum matches, and rolls back if `/health` does not answer
within a minute. GitHub holds no server access or secrets. Logs:
`sudo journalctl -u metrotutka-update`.

## Deploy (Linux server, e.g. EC2)

1. Build: `cd backend && cargo build --release`, then copy `target/release/backend` to `/opt/metrotutka/backend` on the server, and create `/opt/metrotutka/var` owned by a `metrotutka` user.
2. Put `APP_KEY=...` in `/etc/metrotutka.env` (mode 600, never in git).
3. Install `deploy/metrotutka.service` and start it.
4. Install Caddy, put `deploy/Caddyfile` (with your domain) in `/etc/caddy/Caddyfile`, and reload Caddy.
5. Open only ports 80 and 443 to the internet. Allow SSH only from your own address, or use AWS Session Manager. Set a billing alert.
6. Set `BACKEND_URL` in `config.local.json` to `https://your-domain` and build the APK.
7. Install the auto-update: copy `deploy/metrotutka-update` to `/usr/local/sbin/`, `deploy/metrotutka-update.service` and `.timer` to `/etc/systemd/system/`, then `sudo systemctl enable --now metrotutka-update.timer`.

## Backend API

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Liveness check (no key needed) |
| GET | `/trains` | Current snapshot |
| WS | `/live` | Snapshot pushed every 2 s |
| GET | `/timetable` | Today's metro timetable (all trips of the operating day) |

## Timetable and station list

The backend keeps HSL's timetable current by itself: at startup and every night at 04:30 it downloads the new GTFS release if there is one (`TIMETABLE_URL`), builds and checks the metro timetable, and only then replaces the saved copy in `backend/var/` (`TIMETABLE_DIR`, not committed). The download is deleted afterwards; if anything fails, the current timetable stays in use and it retries hourly, up to three times.

A copy is also built into the binary for a first start without network. To refresh that copy by hand:

```bash
cd backend && cargo run -- build-schedule ~/Downloads/hsl.zip data/metro_schedule.json
```

The app's station list only changes if the network does (a new station). Regenerate it with:

```bash
python3 tools/gen_stations.py ~/Downloads/hsl.zip
```

## License

The code is under the [MIT License](LICENSE).

The train data comes from HSL's open data (the HFP real-time feed and the GTFS timetable), © Helsinki Region Transport (HSL), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Metrotutka is not affiliated with HSL.
