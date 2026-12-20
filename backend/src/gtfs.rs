//! Builds the compact metro timetable ([`ScheduleData`]) from an HSL GTFS zip.
//!
//! Reads feed_info, stops, trips, calendar, calendar_dates and stop_times
//! (over 1 GB, streamed). Keeps only metro trips (route ids starting `31M`).
//! Run by the nightly refresh in `timetable.rs`, and by hand with
//! `backend build-schedule <hsl.zip> <out.json>` to refresh the built-in copy.

use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::fs::File;
use std::io::{Read, Seek};
use std::path::Path;

use anyhow::{bail, Context};
use chrono::{Datelike, Duration, NaiveDate};

use crate::schedule::ScheduleData;

pub fn build(zip_path: &Path) -> anyhow::Result<ScheduleData> {
    let mut zip = zip::ZipArchive::new(File::open(zip_path)?).context("not a zip file")?;

    let info = read_csv(&mut zip, "feed_info.txt")?.into_iter().next().context("feed_info.txt is empty")?;
    let valid = [day(&info["feed_start_date"])?, day(&info["feed_end_date"])?];

    let mut platforms: BTreeMap<String, Vec<(f64, f64)>> = BTreeMap::new();
    let mut stop_to_station: HashMap<String, String> = HashMap::new();
    for r in read_csv(&mut zip, "stops.txt")? {
        if r.get("vehicle_type").map(String::as_str) == Some("1") && r.get("location_type").map(String::as_str) == Some("0") {
            platforms.entry(r["stop_name"].clone()).or_default().push((r["stop_lat"].parse()?, r["stop_lon"].parse()?));
            stop_to_station.insert(r["stop_id"].clone(), r["stop_name"].clone());
        }
    }

    // trip_id -> (route_id, hfp dir, service_id)
    let mut trips: HashMap<String, (String, u8, String)> = HashMap::new();
    for r in read_csv(&mut zip, "trips.txt")? {
        if r["route_id"].starts_with("31M") {
            let dir: u8 = r["direction_id"].parse()?;
            trips.insert(r["trip_id"].clone(), (r["route_id"].clone(), dir + 1, r["service_id"].clone()));
        }
    }
    if trips.is_empty() {
        bail!("no metro trips in trips.txt");
    }

    // trip_id -> [(stop_sequence, station, arrival s, departure s)]
    let mut stops: HashMap<String, Vec<(u32, String, i64, i64)>> = HashMap::new();
    {
        let file = zip.by_name("stop_times.txt").context("stop_times.txt missing")?;
        let mut reader = csv::Reader::from_reader(file);
        let header = reader.headers()?.clone();
        let col = |name: &str| header.iter().position(|h| h.trim_start_matches('\u{feff}') == name).context(format!("stop_times.txt has no {name}"));
        let (i_trip, i_arr, i_dep, i_stop, i_seq) = (col("trip_id")?, col("arrival_time")?, col("departure_time")?, col("stop_id")?, col("stop_sequence")?);
        let mut rec = csv::ByteRecord::new();
        while reader.read_byte_record(&mut rec)? {
            let trip = std::str::from_utf8(&rec[i_trip])?;
            if !trips.contains_key(trip) {
                continue;
            }
            let stop = std::str::from_utf8(&rec[i_stop])?;
            let Some(station) = stop_to_station.get(stop) else { continue };
            stops.entry(trip.to_string()).or_default().push((
                std::str::from_utf8(&rec[i_seq])?.parse()?,
                station.clone(),
                secs(std::str::from_utf8(&rec[i_arr])?)?,
                secs(std::str::from_utf8(&rec[i_dep])?)?,
            ));
        }
    }

    let used: BTreeSet<&str> = trips.values().map(|(_, _, s)| s.as_str()).collect();
    let mut dates: BTreeMap<String, BTreeSet<String>> = BTreeMap::new();
    for r in read_csv(&mut zip, "calendar.txt")? {
        if !used.contains(r["service_id"].as_str()) {
            continue;
        }
        let names = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"];
        let mut d = NaiveDate::parse_from_str(&r["start_date"], "%Y%m%d")?;
        let end = NaiveDate::parse_from_str(&r["end_date"], "%Y%m%d")?;
        while d <= end {
            if r[names[d.weekday().num_days_from_monday() as usize]] == "1" {
                dates.entry(r["service_id"].clone()).or_default().insert(d.format("%Y-%m-%d").to_string());
            }
            d += Duration::days(1);
        }
    }
    for r in read_csv(&mut zip, "calendar_dates.txt")? {
        if !used.contains(r["service_id"].as_str()) {
            continue;
        }
        let set = dates.entry(r["service_id"].clone()).or_default();
        let d = day(&r["date"])?;
        match r["exception_type"].as_str() {
            "1" => set.insert(d),
            _ => set.remove(&d),
        };
    }

    let mut patterns: Vec<Vec<(String, i64)>> = Vec::new();
    let mut pattern_index: HashMap<Vec<(String, i64)>, usize> = HashMap::new();
    let mut out_trips = Vec::new();
    for (trip_id, (route, dir, service)) in &trips {
        let Some(st) = stops.get_mut(trip_id) else { continue };
        if st.len() < 2 {
            continue;
        }
        st.sort();
        let start = st[0].3; // first departure
        let pattern: Vec<(String, i64)> = st
            .iter()
            .enumerate()
            .map(|(i, (_, s, arr, dep))| (s.clone(), if i == 0 { *dep } else { *arr } - start))
            .collect();
        let n = patterns.len();
        let idx = *pattern_index.entry(pattern.clone()).or_insert_with(|| {
            patterns.push(pattern);
            n
        });
        let minutes = start / 60;
        out_trips.push((route.clone(), *dir, format!("{:02}:{:02}", (minutes / 60) % 24, minutes % 60), service.clone(), idx));
    }
    out_trips.sort_by(|a, b| (&a.0, a.1, &a.3, &a.2).cmp(&(&b.0, b.1, &b.3, &b.2)));

    Ok(ScheduleData {
        feed_version: info.get("feed_version").cloned().unwrap_or_default(),
        valid,
        stations: platforms
            .into_iter()
            .map(|(name, pts)| {
                let n = pts.len() as f64;
                (name, [pts.iter().map(|p| p.0).sum::<f64>() / n, pts.iter().map(|p| p.1).sum::<f64>() / n])
            })
            .collect(),
        patterns,
        services: dates.into_iter().map(|(s, d)| (s, d.into_iter().collect())).collect(),
        trips: out_trips,
    })
}

fn read_csv<R: Read + Seek>(zip: &mut zip::ZipArchive<R>, name: &str) -> anyhow::Result<Vec<HashMap<String, String>>> {
    let file = zip.by_name(name).with_context(|| format!("{name} missing"))?;
    let mut reader = csv::Reader::from_reader(file);
    let header: Vec<String> = reader.headers()?.iter().map(|h| h.trim_start_matches('\u{feff}').to_string()).collect();
    reader
        .records()
        .map(|r| Ok(header.iter().cloned().zip(r?.iter().map(str::to_string)).collect()))
        .collect()
}

fn secs(t: &str) -> anyhow::Result<i64> {
    let mut it = t.trim().split(':').map(str::parse::<i64>);
    match (it.next(), it.next(), it.next()) {
        (Some(Ok(h)), Some(Ok(m)), Some(Ok(s))) => Ok(h * 3600 + m * 60 + s),
        _ => bail!("bad time {t:?}"),
    }
}

/// GTFS YYYYMMDD -> YYYY-MM-DD.
fn day(s: &str) -> anyhow::Result<String> {
    Ok(NaiveDate::parse_from_str(s.trim(), "%Y%m%d")?.format("%Y-%m-%d").to_string())
}
