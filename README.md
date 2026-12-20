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
| GET | `/mappings` | Shift mapping table |
| POST | `/mappings` | `{"day_type":"Su","line":9,"shift":32}` |

Shift mappings are stored in `backend/data/shift_mappings.json`. Git ignores this file.

## Regenerate the station list

Run this after a new HSL GTFS release:

```bash
python3 tools/gen_stations.py ~/Downloads/hsl.zip
```
