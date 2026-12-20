#!/usr/bin/env python3
"""Generate backend/data/metro_schedule.json from an HSL GTFS zip.

Usage: python3 tools/gen_schedule.py ~/Downloads/hsl.zip

The backend uses this to work out how late each metro train is: the trip is
identified from HFP as (route, direction, start time, operating day), and its
scheduled arrival at each station is compared with when the train actually
stops there.

Output, kept small by sharing stop patterns between trips:
  valid:    [first, last] operating day covered by the GTFS feed (YYYY-MM-DD)
  stations: station name -> [lat, lon] (mean of platform coordinates)
  patterns: list of stop patterns, each [[station, seconds after trip start], ...]
            (arrival time at each station; the first entry is the departure)
  services: service_id -> list of operating days (YYYY-MM-DD) it runs
  trips:    [route_id, hfp_dir, "HH:MM", service_id, pattern index]
            route_id as in HFP `route` (31M1, 31M2, 31M1B, 31M2B); hfp_dir is
            GTFS direction_id + 1; start is the first departure, hours past 24
            folded back (HFP reports 00:15 for GTFS 24:15).

Reading stop_times.txt (over 1 GB) takes a minute or two. The GTFS feed is only
valid for a few weeks: regenerate when HSL publishes a new one.
"""
import csv
import datetime as dt
import io
import json
import sys
import zipfile
from collections import defaultdict
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "backend" / "data" / "metro_schedule.json"


def rows(z, name):
    with z.open(name) as f:
        yield from csv.DictReader(io.TextIOWrapper(f, encoding="utf-8-sig"))


def secs(t: str) -> int:
    h, m, s = t.split(":")
    return int(h) * 3600 + int(m) * 60 + int(s)


def day(s: str) -> str:
    return f"{s[:4]}-{s[4:6]}-{s[6:]}"


def main(zip_path: str) -> None:
    with zipfile.ZipFile(zip_path) as z:
        info = next(rows(z, "feed_info.txt"))
        stations: dict[str, list[tuple[float, float]]] = defaultdict(list)
        stop_to_station = {}
        for r in rows(z, "stops.txt"):
            if r["vehicle_type"] == "1" and r["location_type"] == "0":
                stations[r["stop_name"]].append((float(r["stop_lat"]), float(r["stop_lon"])))
                stop_to_station[r["stop_id"]] = r["stop_name"]

        trips = {}
        for r in rows(z, "trips.txt"):
            if r["route_id"].startswith("31M"):
                trips[r["trip_id"]] = (r["route_id"], int(r["direction_id"]) + 1, r["service_id"])

        stops: dict[str, list[tuple[int, str, int]]] = defaultdict(list)
        with z.open("stop_times.txt") as f:
            reader = csv.reader(io.TextIOWrapper(f, encoding="utf-8-sig"))
            header = next(reader)
            i_trip, i_arr, i_dep, i_stop, i_seq = (
                header.index(c) for c in ("trip_id", "arrival_time", "departure_time", "stop_id", "stop_sequence"))
            for row in reader:
                if row[i_trip] in trips:
                    stops[row[i_trip]].append((int(row[i_seq]), row[i_stop], secs(row[i_arr]), secs(row[i_dep])))

        services_used = {s for (_, _, s) in trips.values()}
        dates: dict[str, set[str]] = defaultdict(set)
        names = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
        for r in rows(z, "calendar.txt"):
            if r["service_id"] not in services_used:
                continue
            d = dt.date.fromisoformat(day(r["start_date"]))
            end = dt.date.fromisoformat(day(r["end_date"]))
            while d <= end:
                if r[names[d.weekday()]] == "1":
                    dates[r["service_id"]].add(d.isoformat())
                d += dt.timedelta(days=1)
        for r in rows(z, "calendar_dates.txt"):
            if r["service_id"] in services_used:
                (dates[r["service_id"]].add if r["exception_type"] == "1" else dates[r["service_id"]].discard)(day(r["date"]))

    patterns: list[list] = []
    pattern_index: dict[str, int] = {}
    out_trips = []
    for trip_id, (route, hfp_dir, service) in trips.items():
        st = sorted(stops.get(trip_id, []))
        if len(st) < 2:
            continue
        start = st[0][3]  # first departure
        pattern = [[stop_to_station[s], (arr if i else dep) - start] for i, (_, s, arr, dep) in enumerate(st)]
        key = json.dumps(pattern, ensure_ascii=False)
        if key not in pattern_index:
            pattern_index[key] = len(patterns)
            patterns.append(pattern)
        h, m = divmod(start // 60, 60)
        out_trips.append([route, hfp_dir, f"{h % 24:02d}:{m:02d}", service, pattern_index[key]])

    out_trips.sort(key=lambda t: (t[0], t[1], t[3], t[2]))
    data = {
        "feed_version": info.get("feed_version", ""),
        "valid": [day(info["feed_start_date"]), day(info["feed_end_date"])],
        "stations": {
            n: [round(sum(p[0] for p in pts) / len(pts), 6), round(sum(p[1] for p in pts) / len(pts), 6)]
            for n, pts in sorted(stations.items())
        },
        "patterns": patterns,
        "services": {s: sorted(d) for s, d in sorted(dates.items())},
        "trips": out_trips,
    }
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"wrote {OUT}: {len(out_trips)} trips, {len(patterns)} patterns, {len(data['services'])} services, "
          f"{OUT.stat().st_size // 1024} KiB")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
