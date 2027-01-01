# Metrotutka: concept

Status: working prototype (Rust backend + Flutter app). Written 2026-12-20.

Metrotutka is a mobile app (Android and iOS) that shows every Helsinki metro train in service right now, with:

1. **Train model**: M100, M200 or M300.
2. **Unit numbers**: for example `117+119` or `309`.
3. **Shift number (vuoronumero)**: the HFP `line` field, for example `9`.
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

- Arrival predictions for any chosen station (built for the user's nearest station on 2026-12-20, at the user's request; see "Own location")
- Favourites and notifications ("an M100 is approaching my station")
- History ("which units ran shift 32 today")
- Depot and out-of-service view
- Home-screen widgets
- Train make-up drawing (cars and units in order, which car is first). Tried and removed on 2026-12-20 until the car logic is clear. M300 cars are A–D, with A at the west end; M100/M200 car numbering is not in the feed. See "No car-level data" and "Which unit is in front".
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
| `spd` at stations | Rarely drops below 2 m/s at a station (only 22 of 125 visits went under 1.5 m/s), so it cannot detect a stop. Delays use the closest approach to the station instead. | Yes, sample of 2026-12-20 |
| `start` + `oday` vs GTFS | Each live train's `(route, dir, start)` on that operating day matches exactly one GTFS trip (by its first departure time). | Yes, all 19 live trains on 2026-12-20 |
| `start` of coupled units | Usually the same for both units of a pair, but **not always**: on 2026-12-21 unit 215 reported the 15:45 trip while its pair 221 (50 m away, same speed, same `line` 8) reported the 10:15 one, for the whole run. The backend joins trains on the same line and direction that share a shift and are within 500 m, keeping the trip that is running by the timetable. | Yes, live 2026-12-21 |
| Parked units | Units can keep sending their last trip while parked after service, so "no message for 2 minutes" never removes them. The backend hides a train that has stood still (within 50 m) for 20 minutes unless it has a shift and its trip is running by the timetable. | Reported by the user, 2026-12-20 |
| Position updates | A unit sends a message every second, but its `lat`/`long` (and `spd`) change only every 2–7 s, in steps of about 50 m; the messages in between repeat the last position. Between stations no position was held longer than 7 s (one 9–22 s hold in a tunnel, likely a signal stop). | Yes, live samples of 2026-12-20 and 2026-12-28 |
| Position during a stop | The whole record **freezes for the stop**, typically 10–60 s, while `spd` keeps its last running value (7–15 m/s). The frozen position lies within about 120 m of the station centre (a few up to 220 m). So a position held for 8 s or more near a station means the train is standing there. The backend sends this as `held_secs`; the app shows a train at a station only while it stands there or is within 80 m of the centre (median: 0 s early and 4 s late, against 11 s early and 14 s late for the old 250 m circle, over 177 stops). | Yes, live samples of 2026-12-20 and 2026-12-28 |
| Two sources per unit, one can be late | Most messages have a whole-second `tst` and no `line`, and repeat the last position. About every 5 s comes one with fractional seconds and `line`. Messages arrive out of `tst` order, mostly by 1–3 s, but unit 159 had some 3–23 s old, up to 680 m behind. The backend takes only the shift from a message older than the unit's last one. | Yes, sample of 2026-12-20 and live 2027-01-01 |
| Position of a coupled train | The units of a pair report positions 0–50 m apart (up to about 200 m), so following whichever reported last made the train jump back and forth (44 times in the 8-minute sample). The backend always follows the same unit, unless the two are over 300 m apart: then the one that moved last is right and the other is stuck. The same rule decides which of two trains keeps a shift they both report. | Yes, sample of 2026-12-20 |
| Separate trains on one trip | The feed can put units of different trains on the same trip: on 2027-01-01 units 211+219 stood at the western end with no shift on the 13:12 M1 trip, while 312 was running that trip 17 km away with shift 21. Grouped by trip alone they were one train that jumped between both places. The backend therefore joins units only if they are the same model and within 500 m, and measures the delay per unit. | Yes, live 2027-01-01 |
| `stop` | Next or current stop ID (GTFS `stop_id`). Sometimes `null`. **Not used:** the app works out each train's station from `lat`/`long` instead. | Yes |
| `loc` | Always `MAN` in the sample. Positions are not raw GPS. | Yes |
| `seq` | The docs say it numbers the units within a train. In practice it was **always 1**, so do not use it to pair units. | Yes, it is useless |
| `line` | **The shift number (vuoronumero).** See below. | Yes. Confirmed by the user on 2026-12-20 |
| `jrn`, `dl`, `odo`, `drst` | Absent or null for the metro. | Yes |

The metro sends **only `vp` (position) events**. It sends no arr, dep or door events, and no driver or block sign-in events (per the docs).

### Delay data (checked 2026-12-20)

- **HFP `dl` (delay)**: `null` in all 15,442 metro messages of the recorded sample, so HFP gives no delay for the metro.
- **GTFS-RT trip updates** (`https://realtime.hsl.fi/realtime/trip-updates/v2/hsl`, public, no key): about 19 metro trips at a time, with arrival and departure times per stop. The `delay` field was `0` for every stop event, metro and bus alike, so it cannot be used as a delay. Whether the times are live predictions or just the timetable has not been checked.
- **GTFS-RT service alerts** (`https://realtime.hsl.fi/realtime/service-alerts/v2/hsl`, public, no key): about 19 alerts at a time, some targeting routes `31M1`/`31M2`, with text in Finnish, Swedish and English and a link to hsl.fi. This is the source for *why* there is a disruption.
- **Own calculation (built)**: each train's trip is known (`route`, `dir`, `start`, `oday`), and GTFS `stop_times` gives its scheduled time at every station. Comparing that with when the train is actually at a station (worked out from coordinates) gives a delay. Every live train's `(route, dir, start)` matched exactly one timetable trip on 2026-12-20.
- **Reported speed does not show stops**: in the sample, only 22 of 125 station visits ever reported a speed under 1.5 m/s. Underground most visits bottom out at 2–3 m/s. So "stopped" cannot be detected from `spd`. The moment of **closest approach** to the station centre is used instead. On the sample it gave delays from −56 s to +125 s (median +31 s), and coupled units agreed within about 5 s.

### Delays and disruption notices (built 2026-12-20)

- The timetable comes from HSL's official GTFS release (`https://infopalvelut.storage.hsldev.com/gtfs/hsl.zip`, about 88 MB, public). A release covers about two months, with each day's service (weekday, Saturday, Sunday or holiday specials) listed in its calendar files. The backend (`gtfs.rs`) reduces it to a compact metro timetable: about 800 KiB, with 16,064 trips sharing 22 stop patterns, plus service days.
- **Refreshed automatically (built 2026-12-20, `timetable.rs`)**: at startup and every night at 04:30 Helsinki time the backend asks HSL for the release, sending the version tag (ETag) of the one it has. HSL answers "unchanged" when there is nothing new. A new release is downloaded and built, then checked: it must cover today, have every station, have consistent stop patterns and at least 50 trips today for each line and direction. Only then is the saved copy (`var/metro_schedule.json`) replaced, with an atomic rename, and the live state switched to it. The download is always deleted. On failure the current timetable stays in use, with up to three hourly retries before waiting for the next night. Tested on 2026-12-20: a full download and switch took about 20 s, a restart got "unchanged", and a truncated zip was rejected with the saved copy left untouched.
- A copy is built into the binary (`backend/data/metro_schedule.json`) for a first start without network; `backend build-schedule <zip> <out>` refreshes it. If no timetable covers today, trains just show no delay.
- For each trip, the backend keeps the last station passed and the delay there (the closest-approach time minus the scheduled arrival). The origin station is skipped. While a train is overdue at its next station, the delay shown grows with the clock, so a train stuck in a tunnel still shows as late. A train gets no delay until it has passed one station, for example right after a backend restart.
- GTFS metro times are whole minutes, so delays of ±1 min are noise. The app shows a delay only from **2 minutes**: a red `+N` on the line view chip, "Myöhässä N min" in the train list and a "Aikataulu" row on the detail screen.
- Disruption notices: the backend polls the service alerts feed every 60 s and keeps alerts that target a `31M…` route (or route type 1) and are active now. It keeps only the Finnish text and the link. The app shows the first notice as a red banner under the search field. Tapping it lists all notices, with a link to hsl.fi. On 2026-12-20 the only metro alert was a New Year's Eve notice active from 31.12. 04:00, so it was tested with a local fake feed (`ALERTS_URL`).

### Coupled units

A train made of two units (M100 and M200 pairs) appears as **two vehicles**. They share the same `route`, `dir`, `start` and `line`. Group them by `(route, dir, start)`, or by `line` when it is present, and only if they are the same model and close together.

Examples from the sample: `117+119` (line 9), `201+217` (line 16), `127+173` (line 13). Every M300 in the sample appeared as a single `veh`.

**No car-level data (verified 2026-12-20)**: all 15,442 messages in the sample carry the same fields (`desi, dir, oper, veh, tst, tsi, spd, hdg, lat, long, acc, dl, odo, drst, oday, start, loc, stop, route, occu, seq`, plus `line` in about 16% of messages). Nothing identifies individual cars, car letters or which way round a unit is.

**Which unit is in front (verified 2026-12-20, not yet used)**: the feed has no field for coupling order, but each unit reports its own GPS. Interpolating one unit's position to the other's timestamps and projecting the gap onto the heading gives about ±45 m (one unit length) between the units. Over the 8-minute sample, about a third of the pairs reported positions within 3 m of each other (identical or stale fixes, no signal). The rest were clear, with 85–100% of readings agreeing on which unit leads. One pair (141+163) swapped order after turning round at the terminus, as it physically should. A majority vote over recent readings should therefore give the front-to-back order of a two-unit train. The feed says nothing about which way round a unit is, which car of a unit is at the front, or individual car numbers.

### The `line` field is the shift number (vuoronumero)

- HSL's docs call `line` an "internal line descriptor, not meant to be useful for external use". **It is undocumented for the metro and could change without notice.**
- In the sample it held values from 1 to 21.
- Each value belonged to exactly one train.
- Both units of a coupled train always had the same value.
- **It appears in only about 22% of messages.** The backend must cache the last known `line` per vehicle.
- **The user confirmed on 2026-12-20 that `line` is the shift number (vuoronumero).** It is shown in the app as-is, with no mapping or prefix: `9`, not `L9` or `#9`. The app shows `?` until the feed has reported it for a train.
- It stays the same when a train turns around at the end of the line. This was seen three times out of three on 2026-12-20: 141+163 kept 15, 117+119 kept 9, and 129+157 kept 1. The capture is in `data/samples/hfp_metro_2026-12-20_1652-1700.txt`.

### 2. HSL GTFS static timetable

- File: `hsl.zip` from HSL. The user's copy is in `~/Downloads/hsl.zip`, feed version 2026-12-19, valid 2026-12-18 to 2027-02-15.
- Metro routes: `31M1` (mostly Kivenlahti – Vuosaari) and `31M2` (mostly Tapiola – Mellunmäki).

### Which line goes where (verified 2026-12-20, corrected 2026-12-28)

The usual pattern:

| Line | Westbound terminus | Eastbound terminus | Shared trunk |
|---|---|---|---|
| **M1** | Kivenlahti | Vuosaari (via Puotila, Rastila) | Tapiola – Itäkeskus |
| **M2** | Tapiola | Mellunmäki (via Myllypuro, Kontula) | Tapiola – Itäkeskus |

- **The line number does not decide the branch.** Some trips differ: in the timetable of Monday 2026-12-28, 10 M1 trips ran Mellunmäki – Kivenlahti (one at 04:57, then every departure from Mellunmäki from 21:17 on), and 7 M2 trips ran Kivenlahti – Mellunmäki. The M1 trips were seen live that evening. A few morning trips start at Itäkeskus.
- The destination does not tell a westbound train's branch, so the backend sends each trip's first station from the timetable (`from`). Position alone cannot tell the branches apart within about 700 m of Itäkeskus, because the track to Myllypuro curves.
- The lines split east of Itäkeskus.
- GTFS: every one of the 15,733 metro trips has exactly these headsigns (M1: Vuosaari / Kivenlahti, M2: Mellunmäki / Tapiola), with no short-turns in the timetable.
- Live feed: the 8-minute sample showed the same four combinations and nothing else.
- `trips2.txt` has a `block_id` column. **It is empty for all 15,733 metro trips**, so GTFS gives no shift numbers for the metro. (Buses do have block IDs.)
- Service IDs distinguish day types: `Ma`, `Ti`, `Ke`, `To`, `Pe`, `La`, `Su`, plus holiday variants such as `K20261225` and `UA`. A holiday timetable period runs from 2026-12-21 to 2027-01-05.
- Use GTFS for station names and coordinates only.

## Architecture

```
HSL HFP (MQTT) ──► Rust backend ──► Flutter app (Android + iOS)
                    • caches state per vehicle
                    • remembers the last shift number (`line`)
                    • groups units into trains
                    • pushes a snapshot every 2–3 s
```

A backend is used rather than connecting the app directly to the feed, for these reasons:

- The metro feed is about 35 messages per second, which is too much data and battery for phones.
- The shift number (`line`) arrives intermittently and needs a shared cache.

### Backend (Rust)

| Concern | Crate |
|---|---|
| Async runtime | `tokio` |
| MQTT client | `rumqttc` (TLS) |
| JSON | `serde`, `serde_json` |
| HTTP and WebSocket | `axum` |
| Logging | `tracing` |

What the backend does:

1. Subscribe to `/hfp/v2/journey/ongoing/vp/metro/#`.
2. Keep `HashMap<veh, VehicleState>`, where `VehicleState` holds position, route, dir, start, the last known shift number (`line`) and `last_seen`.
3. Drop vehicles that have not been seen for about 2 minutes.
4. Group vehicles into trains by `(route, dir, start)`, model and distance.
5. Derive the model from `veh`.
6. Serve the snapshot.
7. Log a warning if no message has carried `line` for N minutes, which would mean HSL has changed the field.

Endpoints for the MVP:

- `GET /trains`: current snapshot.
- `WS /live`: snapshot pushed every 2–3 seconds.

### Access control (built 2026-12-20)

The APK is handed out directly, not through an app store, so Play Integrity and
App Attest cannot be used. Instead:

- **App key:** the app sends `x-app-key`, built in at build time from the git-ignored `app/config.local.json`; the server checks it against `APP_KEY` (constant-time compare). `/health` is open. The key is not a real secret (it can be extracted from the APK); if it leaks, change it on the server and give out a new APK.
- **Rate limits:** per client address, 120 requests a minute and 4 open live connections (env `RATE_PER_MINUTE`, `MAX_LIVE_PER_CLIENT`). Behind Caddy, `TRUST_PROXY=1` reads the client address from `X-Forwarded-For`.
- **HTTPS:** Caddy in front (`deploy/Caddyfile`), backend bound to localhost (`deploy/metrotutka.service`).

### Snapshot format

```json
{
  "generated_at": "2026-12-20T14:50:03Z",
  "trains": [
    {
      "units": [117, 119],
      "model": "M100",
      "route": "M1",
      "direction": "1",
      "headsign": "Vuosaari",
      "from": "Kivenlahti",
      "start": "16:42",
      "shift": 9,
      "lat": 60.1745,
      "lon": 24.7823,
      "speed": 12.5,
      "heading": 90,
      "last_seen": "2026-12-20T14:50:01Z"
    }
  ]
}
```

`shift` is the HFP `line` value. It is `null` until the train has reported it. `from` is the first station of the trip, from the timetable; `null` when the trip is not in it.

The snapshot carries no next-stop field. The app works out the station itself (see below).

### App (Flutter)

| Concern | Choice |
|---|---|
| Live connection | `web_socket_channel` |
| State | `StreamBuilder` (no state library yet) |
| Line diagram | Plain widgets (station rows and gap rows) |
| Stations and geometry | `lib/stations.g.dart`, generated from GTFS by `tools/gen_stations.py` (station order, coordinates and segment run times) |
| Delays and notices | Worked out by the backend (`delay` per train, `alerts` in the snapshot); links open with `url_launcher` |
| Theme | Light, dark or follow the system. A button in the app bar cycles through them, and the choice is saved with `shared_preferences` |

**Station from position** (`app/lib/position.dart`): the train's coordinates are projected onto its trip's station sequence. The ends of the trip (`from` and the destination) pick the branch; the line number (M1: Kivenlahti – Vuosaari, M2: Tapiola – Mellunmäki) only fills in what they leave open.

- If the train is within 250 m of a station centre, it is **at** that station. In the live sample, stopped trains were within 130 m for 90% of messages and 223 m at worst.
- Otherwise it is **between** the two adjacent stations, and its direction decides which one is next.
- A test replays the recorded live sample to check this.

**Time to next station** (`TrackPosition.secondsToNext`, `Train.secondsToNext`):

- Estimate = the segment's run time × the share of the segment still to travel. A train standing at a station gets the full run time to the next one.
- The estimate counts down from the train's last position report, so it keeps ticking between updates.
- It is shown rounded: `saapuu` under 5 s, 5 s steps under a minute, then 10 s steps (`1 min 20 s`).
- Segment run times come from GTFS. Metro times there are whole minutes, so most raw segment means are exactly 120 s. Each value is therefore the average of the raw mean over all metro trips and a distance fit over all segments (about 56 s + 45 s/km, spread around the fit about 15 s). See `tools/gen_stations.py`.
- Accuracy has not been checked against observed arrivals yet. Do that with a longer live capture before relying on it.

**Direction**: the line runs down the middle of the line view with the station names on it (since 2026-12-28, at the user's request), and has a lane on each side: **Itään** (↓ Vuosaari · Mellunmäki) on the left and **Länteen** (↑ Kivenlahti · Tapiola) on the right, each with its own tint (swapped on 2026-12-25 at the user's request; `laneOrder` sets it for every two-column view). Each train sits in its direction's lane. A train at a station is linked to it: the station's name fills with orange and a short orange line runs to the train's chip (since 2026-12-29); a train between stations and a "?" departure have no link. The lane header stays pinned at the top while the line scrolls. Tapping a lane's header picks a destination (Kaikki, the two line ends, plus any short-turn destination a live train shows), and that lane then shows only trains going there; the header reads "Vain Vuosaari" and so on. The choice is not saved. Which lane a train goes in comes from HFP `dir` (2 = westbound), not from the destination name, so short turns land in the right lane. Every train chip carries its own ↑/↓ arrow and destination, so the direction reads even without the header. A chip shows the shift (on a pill in the model's colour, with one, two or three white dots on its bottom edge for M100, M200 and M300, so the model reads without colour), the line (M1/M2), the time to the next station and the destination. On the branches, where the lanes are narrow, the chip leaves out the destination while it shows a time. Unit numbers are left to the detail screen. The list shows a direction arrow and the time to the next station on every row.

Screens in the MVP:

1. **Live line view**: a schematic line from Kivenlahti to Itäkeskus, then splitting into two branches side by side, Mellunmäki on the left and Vuosaari on the right (`branchOrder`), each with an eastbound and a westbound lane. Trains are shown at their station, or between two stations, in their direction's lane, with the time to the next station. Each train's label is a pill in its model's colour (M100 slate, M200 teal, M300 violet) holding the shift number, for example `9`, or `?` until it is reported. A shift search, shared with the train list, narrows the line to the matching trains and scrolls to the best match.
2. **Train list**: every train in service, searchable by shift number (the same search box as the line view) (vuoronumero: exact match first, then numbers that start with what was typed; a train with no reported shift cannot be found) and filterable by model. The row header shows the current station → next station, the subtitle shows the model → destination, and the right side shows a direction arrow and the time to the next station.
3. **Train detail**: units, model, vuoronumero, direction, location, next station, time to the next station, speed, trip start and last seen.

**Own location (opt-in)**: a location button in the app bar asks for location permission only when tapped. With permission, the app finds the station nearest to the user (straight-line distance to each station's coordinates), and marks that station on the line view with a pin and a highlighted name. There is no nearest-station text (removed on 2026-12-20 at the user's request: the highlight is enough). On first fix the line scrolls there. **Next arrivals** (built 2026-12-20): a strip under the search box shows the next westbound and next eastbound train to reach that station, following the lane destination choice. Tapping it opens a live list of every train on its way there in two columns, eastbound on the left and westbound on the right (the same order as the line view's lanes, swapped on 2026-12-25 at the user's request), each soonest first, with the estimated time and clock time; a card opens that train. The strip can be folded to its title line with the arrow on the right, and the app remembers that. The estimate is the live time to the train's next station plus the timetable run time of each later segment (GTFS times run station to station, so stops are included). Trains are skipped when the station is behind them, on the other branch or past where they turn back. Trains not running yet come from the timetable (built 2026-12-20): the app fetches today's metro timetable from the backend (`GET /timetable`, about 50 KiB, all trips of the operating day) every 30 minutes and works out the station times itself, so the user's location never reaches the backend. A timetable trip is left out when a live train has the same line, direction and start (the live estimate wins) or when its time at the station has passed. Scheduled trains show an "Aikataulu" tag instead of a shift number (the shift is only known once the train runs) and cannot be opened. The strip falls back to the timetable when no live train is on its way, and the list runs to the end of the operating day. Each column shows 6 trains at first; "Näytä lisää (N)" adds 6 more, and "Ei enempää junia tänään." marks the end of the day. **Any station** (built 2026-12-20): tapping a station's name on the line view opens the same arrivals list for that station, with or without location on. The coordinates stay on the device: they are never sent to the backend or anywhere else. The choice is remembered, and the app never asks for permission again on its own. Only if permission is denied, location is off or no fix can be had does a short Finnish notice appear under the search box.

## Risks

- The shift number comes from `line`, which HSL documents as internal. HSL may change or remove it, and the app's core feature depends on it. The backend logs a warning when it stops arriving.
- Licence: HSL open data is believed to be CC BY 4.0, so credit HSL in the app. Verify this before publishing.
- Positions are `MAN` (manual or derived), not GPS. Treat them as approximate, and snap them to the line in the UI.

## Tools

- `tools/hfp_probe.py`: a dependency-free Python MQTT subscriber used for the live samples. Run it as `python3 tools/hfp_probe.py '/hfp/v2/journey/ongoing/vp/metro/#' 20` to print 20 seconds of topic and payload lines.
