# Metrotutka: concept

Status: concept, no code yet. Written 2026-12-20.

Metrotutka is a mobile app (Android and iOS) that shows every Helsinki metro train in service right now, with:

1. **Train model**: M100, M200 or M300.
2. **Unit numbers**: for example `117+119` or `309`.
3. **Shift number**: the running number the train is operating, for example "shift 32".
4. **Location**: where the train is on the line.

## Language: Finnish only

The app is **Finnish only**. Every user-visible string must be in Finnish: screen titles, labels, buttons, errors, empty states, dialogs, the app name in the launcher, and the built-in Material texts (the app's locale is fixed to `fi_FI`). Do not add English or other languages, a language switcher, or English fallbacks.

- All UI strings live in `app/lib/strings.dart`. Add new text there, in Finnish, rather than writing strings inline in widgets.
- Use the established terms: shift = **vuoro**, shift number = **vuoronumero**, train = **juna**, unit = **yksikkö**, station = **asema**, direction = **suunta**, model = **malli**. Station names use their Finnish forms as they appear in HSL GTFS.
- Backend log messages and API error strings are not shown to users and may stay in English. The app shows its own Finnish message instead of a raw backend error.
- Project documentation (this file, README) and code stay in English.

## Scope

### In scope now (MVP)

Live data only: for each metro train currently in service, its model, unit numbers, shift number and location. That is enough for the first version.

### Out of scope for now (possible later)

Do not build these until the MVP works:

- Arrival predictions and next-stop times in the UI
- Favourites and notifications ("an M100 is approaching my station")
- History ("which units ran shift 32 today")
- Depot and out-of-service view
- Home-screen widgets
- Other modes (trams, trains, buses)

## Data sources

### 1. HSL high-frequency positioning (HFP): the live source

- Docs: https://digitransit.fi/en/developers/apis/5-realtime-api/vehicle-positions/high-frequency-positioning/
- Broker: `mqtts://mqtt.hsl.fi:8883` (TLS). For browsers, use `wss://mqtt.hsl.fi:443`. No authentication is needed.
- Metro topic: `/hfp/v2/journey/ongoing/vp/metro/#`
- Topic layout: `/hfp/v2/<journey_type>/<temporal_type>/<event_type>/<mode>/<operator_id>/<vehicle_number>/<route_id>/<direction_id>/<headsign>/<start_time>/<next_stop>/<geohash_level>/<geohash>/<sid>/#`
- Payload: JSON of the form `{"VP": {...}}`

Example metro message captured on 2026-12-20:

```
/hfp/v2/journey/ongoing/vp/metro/0050/00217/31M1/1/Vuosaari/16:36/2214601/4/60;24/17/78/42
{"VP":{"desi":"M1","dir":"1","oper":50,"veh":217,"tst":"2026-12-20T14:50:01.456Z","tsi":1797778201,
"spd":2.4,"hdg":90,"lat":60.174460739,"long":24.782302006,"acc":null,"dl":null,"odo":null,"drst":null,
"oday":"2026-12-20","line":"16","start":"16:36","loc":"MAN","stop":2214601,"route":"31M1","occu":0,"seq":1}}
```

### Verified facts about metro HFP data

These come from a 20-second live sample on Sunday 2026-12-20 at about 16:50 local time: 690 messages from 27 units in about 18 trains.

| Field | Meaning for the metro | Verified? |
|---|---|---|
| `oper` | Always `50` (HKL-Metroliikenne). | Yes |
| `veh` | The real unit number painted on the car, for example 117, 217 or 309. | Yes. Values match the fleet number ranges. |
| First digit of `veh` | Model: `1xx` = M100, `2xx` = M200, `3xx` = M300. | Yes, consistent with the sample |
| `desi` / `route` | `M1` / `31M1` or `M2` / `31M2`. | Yes |
| `dir` | `1` = eastbound (towards Vuosaari or Mellunmäki), `2` = westbound (towards Kivenlahti or Tapiola). HFP `1` = GTFS `0`, and HFP `2` = GTFS `1`. | Yes, live and GTFS |
| `start` | Scheduled trip start, `HH:mm` local time. | Yes |
| `lat`, `long`, `spd`, `hdg` | Position, speed (m/s) and heading. | Present |
| `stop` | Next or current stop ID (GTFS `stop_id`). Sometimes `null`. **Not used:** the app works out each train's station from `lat`/`long` instead. | Yes |
| `loc` | Always `MAN` in the sample. Positions are not raw GPS. | Yes |
| `seq` | The docs say it numbers the units within a train. In practice it was **always 1**, so do not use it to pair units. | Yes, it is useless |
| `line` | **Candidate shift or running number.** See below. | Partly |
| `jrn`, `dl`, `odo`, `drst` | Absent or null for the metro. | Yes |

The metro sends **only `vp` (position) events**. It sends no arr, dep or door events, and no driver or block sign-in events (per the docs).

### Coupled units

A train made of two units (M100 and M200 pairs) appears as **two vehicles**. They share the same `route`, `dir`, `start` and `line`. Group them by `(route, dir, start)`, or by `line` when it is present.

Examples from the sample: `117+119` (line 9), `201+217` (line 16), `127+173` (line 13). Every M300 in the sample appeared as a single `veh`.

### The `line` field (the key to shift numbers)

- HSL's docs call `line` an "internal line descriptor, not meant to be useful for external use". **It is undocumented for the metro and could change without notice.**
- In the sample it held values from 1 to 21.
- Each value belonged to exactly one train.
- Both units of a coupled train always had the same value.
- **It appears in only about 22% of messages.** The backend must cache the last known `line` per vehicle.
- The working hypothesis is that it is a per-day running number. It is **not yet known** whether it matches the official shift numbers that staff use. The user expects numbers such as 32, which were not in the sample.

### 2. HSL GTFS static timetable

- File: `hsl.zip` from HSL. The user's copy is in `~/Downloads/hsl.zip`, feed version 2026-12-19, valid 2026-12-18 to 2027-02-15.
- Metro routes: `31M1` (Kivenlahti – Vuosaari) and `31M2` (Tapiola – Mellunmäki).

### Which line goes where (verified 2026-12-20)

| Line | Westbound terminus | Eastbound terminus | Shared trunk |
|---|---|---|---|
| **M1** | Kivenlahti | Vuosaari (via Puotila, Rastila) | Tapiola – Itäkeskus |
| **M2** | Tapiola | Mellunmäki (via Myllypuro, Kontula) | Tapiola – Itäkeskus |

- Only M1 runs west of Tapiola (Urheilupuisto – Kivenlahti).
- The lines split east of Itäkeskus.
- GTFS: every one of the 15,733 metro trips has exactly these headsigns (M1: Vuosaari / Kivenlahti, M2: Mellunmäki / Tapiola), with no short-turns in the timetable.
- Live feed: the 8-minute sample showed the same four combinations and nothing else.
- `trips2.txt` has a `block_id` column. **It is empty for all 15,733 metro trips**, so GTFS gives no shift numbers for the metro. (Buses do have block IDs.)
- Service IDs distinguish day types: `Ma`, `Ti`, `Ke`, `To`, `Pe`, `La`, `Su`, plus holiday variants such as `K20261225` and `UA`. A holiday timetable period runs from 2026-12-21 to 2027-01-05.
- Use GTFS for station names, stop IDs and line geometry only.

## Getting shift numbers: the manual mapping plan

There is no official public source of metro shift numbers. The plan is:

1. The user sees a train and knows its real shift number, for example "units 117+119 are shift 32".
2. The live data shows those units with `line = 9`.
3. Store the mapping `(day_type, line) → shift`, for example `(Su, 9) → 32`.
4. Once the table is complete, every train in the app gets a shift number.

The app should provide a **"tag this train"** action: tap a train, enter the shift number, and the server stores the mapping.

Things to verify while collecting mappings:

- [~] `line` stays constant for a train through turnarounds at the end of the line. There is one positive example so far. A planned one-hour log was cut short at about 8 minutes (2026-12-20, 16:52–17:00, 15,442 messages, saved as `data/samples/hfp_metro_2026-12-20_1652-1700.txt`). In it, units 141+163 turned at Mellunmäki: their trip changed from M2 dir 1, start 16:16, to dir 2, start 16:57, and they kept `line` 15. No other train turned around during the capture. In that window, `line` values ranged from 1 to 21. When the backend ran at about 17:08, two more trains showed the same thing: 117+119 kept `line` 9 after reversing from Vuosaari-bound to Kivenlahti-bound, and 129+157 kept `line` 1 after reversing from Mellunmäki-bound to Tapiola-bound. That makes three for three. Still, confirm across a full day.
- [ ] Mappings repeat week to week, so (Su, 9) means the same shift every Sunday.
- [ ] Whether weekday, Saturday and Sunday need separate tables. This is likely.
- [ ] Whether the holiday or new timetable periods renumber `line`.
- [ ] Whether there is a simple rule from `line` to shift, such as an offset or ordering. If there is, most manual mapping becomes unnecessary.

Until a train's `line` is mapped, show the raw `line` value as a fallback, labelled as such.

## Architecture

```
HSL HFP (MQTT) ──► Rust backend ──► Flutter app (Android + iOS)
                    • caches state per vehicle
                    • remembers the last `line`
                    • groups units into trains
                    • applies the shift table
                    • pushes a snapshot every 2–3 s
```

A backend is used rather than connecting the app directly to the feed, for these reasons:

- The metro feed is about 35 messages per second, which is too much data and battery for phones.
- `line` arrives intermittently and needs a shared cache.
- The shift table should be updatable without releasing a new app version.

### Backend (Rust)

| Concern | Crate |
|---|---|
| Async runtime | `tokio` |
| MQTT client | `rumqttc` (TLS) |
| JSON | `serde`, `serde_json` |
| HTTP and WebSocket | `axum` |
| Storage (shift mappings) | `sqlx` + SQLite |
| Logging | `tracing` |

What the backend does:

1. Subscribe to `/hfp/v2/journey/ongoing/vp/metro/#`.
2. Keep `HashMap<veh, VehicleState>`, where `VehicleState` holds position, stop, route, dir, start, the last known `line` and `last_seen`.
3. Drop vehicles that have not been seen for about 2 minutes.
4. Group vehicles into trains by `(route, dir, start)`.
5. Derive the model from `veh`.
6. Look up the shift number with `(day_type(oday), line)`.
7. Serve the snapshot.
8. Log a warning if no message has carried `line` for N minutes, which would mean HSL has changed the field.

Endpoints for the MVP:

- `GET /trains`: current snapshot.
- `WS /live`: snapshot pushed every 2–3 seconds.
- `POST /mappings`: body `{ "day_type", "line", "shift" }`. Used by "tag this train".
- `GET /mappings`: the current table.

### Snapshot format (draft)

```json
{
  "generated_at": "2026-12-20T14:50:03Z",
  "trains": [
    {
      "units": [117, 119],
      "model": "M100",
      "route": "M1",
      "headsign": "Vuosaari",
      "line": 9,
      "shift": 32,
      "lat": 60.1745,
      "lon": 24.7823,
      "last_seen": "2026-12-20T14:50:01Z"
    }
  ]
}
```

`shift` is `null` when the train has no mapping. `line` is `null` when the train has not reported it yet.

The snapshot carries no next-stop field. The app works out the station itself (see below).

### App (Flutter)

| Concern | Choice |
|---|---|
| Live connection | `web_socket_channel` |
| State | `StreamBuilder` (no state library yet) |
| Line diagram | Plain widgets (station rows and gap rows) |
| Stations and geometry | `lib/stations.g.dart`, generated from GTFS by `tools/gen_stations.py` (station order and coordinates) |

**Station from position** (`app/lib/position.dart`): the train's coordinates are projected onto its route's station sequence (M1: Kivenlahti – Vuosaari, M2: Tapiola – Mellunmäki).

- If the train is within 250 m of a station centre, it is **at** that station. In the live sample, stopped trains were within 130 m for 90% of messages and 223 m at worst.
- Otherwise it is **between** the two adjacent stations, and its direction decides which one is next.
- A test replays the recorded live sample to check this.

Screens in the MVP:

1. **Live line view**: a schematic line from Kivenlahti to Itäkeskus, branching to Vuosaari and Mellunmäki. Trains are shown at their station, or on the line between two stations. Each train's label is a pill in its model's colour holding the shift number (`#32`), or the raw `line` value (`L9`) until the shift is mapped.
2. **Train list**: every train in service, filterable by model.
3. **Train detail**: units, model, shift, `line`, route and direction, location, last seen, and a "tag this train" action.

## Risks

- `line` is undocumented and internal. HSL may change or remove it, and the app's core feature depends on it.
- `line` may not equal the official shift numbers. The manual mapping is meant to cover this.
- Licence: HSL open data is believed to be CC BY 4.0, so credit HSL in the app. Verify this before publishing.
- Positions are `MAN` (manual or derived), not GPS. Treat them as approximate, and snap them to the line in the UI.

## Tools

- `tools/hfp_probe.py`: a dependency-free Python MQTT subscriber used for the live samples. Run it as `python3 tools/hfp_probe.py '/hfp/v2/journey/ongoing/vp/metro/#' 20` to print 20 seconds of topic and payload lines.
