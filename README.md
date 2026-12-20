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

## Backend API

| Method | Path | Purpose |
|---|---|---|
| GET | `/health` | Liveness check |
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
