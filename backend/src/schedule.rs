//! The metro timetable, generated from HSL GTFS by tools/gen_schedule.py and
//! built into the binary. Used to work out how late each train is.
//!
//! A train's trip is identified from HFP as (route, direction, start, operating day).
//! Its delay is measured when it stops at a station: the time it stopped minus the
//! scheduled arrival there. GTFS metro times are whole minutes, so delays under
//! a minute or so are rounding noise.

use std::collections::{HashMap, HashSet};

use chrono::{DateTime, Duration, NaiveDate, NaiveTime, TimeZone, Utc};
use chrono_tz::Europe::Helsinki;
use serde::Deserialize;

const DATA: &str = include_str!("../data/metro_schedule.json");

/// A train within this distance of a station centre counts as at the station.
/// Stopped trains were within 223 m of the station centre at worst on live data.
pub const AT_STATION_M: f64 = 250.0;

#[derive(Deserialize)]
struct Raw {
    valid: [String; 2],
    stations: HashMap<String, [f64; 2]>,
    patterns: Vec<Vec<(String, i64)>>,
    services: HashMap<String, Vec<String>>,
    trips: Vec<(String, u8, String, String, usize)>,
}

pub struct Schedule {
    pub valid: (String, String),
    stations: HashMap<String, (f64, f64)>,
    /// Each pattern: (station, seconds after trip start), in travel order.
    patterns: Vec<Vec<(String, i64)>>,
    /// (service_id, operating day) pairs the service runs on.
    runs: HashSet<(String, String)>,
    /// (route_id, hfp dir, "HH:MM") -> [(service_id, pattern)]
    trips: HashMap<(String, u8, String), Vec<(String, usize)>>,
}

/// One scheduled trip: when it starts and its stops.
pub struct Trip<'a> {
    pub start: DateTime<Utc>,
    pub stops: &'a [(String, i64)],
}

impl Trip<'_> {
    /// Scheduled arrival at the stop with this index.
    pub fn at(&self, i: usize) -> DateTime<Utc> {
        self.start + Duration::seconds(self.stops[i].1)
    }
}

impl Schedule {
    pub fn load() -> anyhow::Result<Self> {
        Self::parse(DATA)
    }

    fn parse(json: &str) -> anyhow::Result<Self> {
        let raw: Raw = serde_json::from_str(json)?;
        let mut trips: HashMap<_, Vec<_>> = HashMap::new();
        for (route, dir, start, service, pattern) in raw.trips {
            trips.entry((route, dir, start)).or_default().push((service, pattern));
        }
        let runs = raw
            .services
            .into_iter()
            .flat_map(|(s, days)| days.into_iter().map(move |d| (s.clone(), d)))
            .collect();
        Ok(Self {
            valid: (raw.valid[0].clone(), raw.valid[1].clone()),
            stations: raw.stations.into_iter().map(|(k, [a, b])| (k, (a, b))).collect(),
            patterns: raw.patterns,
            runs,
            trips,
        })
    }

    /// The scheduled trip for an HFP train, if the timetable has exactly one.
    pub fn trip(&self, route_id: &str, dir: &str, start: &str, oday: &str) -> Option<Trip<'_>> {
        let dir: u8 = dir.parse().ok()?;
        let candidates = self.trips.get(&(route_id.to_string(), dir, start.to_string()))?;
        let mut active = candidates.iter().filter(|(s, _)| self.runs.contains(&(s.clone(), oday.to_string())));
        let (_, pattern) = active.next()?;
        if active.next().is_some() {
            return None; // ambiguous: better no delay than a wrong one
        }
        Some(Trip { start: trip_start(oday, start)?, stops: &self.patterns[*pattern] })
    }

    /// The stop in `trip` nearest to the position, if within [`AT_STATION_M`]: (index, metres).
    pub fn stop_at(&self, trip: &Trip, lat: f64, lon: f64) -> Option<(usize, f64)> {
        trip.stops
            .iter()
            .enumerate()
            .filter_map(|(i, (name, _))| self.stations.get(name).map(|&(a, b)| (i, meters(lat, lon, a, b))))
            .filter(|&(_, m)| m <= AT_STATION_M)
            .min_by(|a, b| a.1.total_cmp(&b.1))
    }
}

/// Trip start as a UTC instant. HFP gives the start in Helsinki local time on the
/// operating day; starts before 04:00 belong to the night after it (GTFS 24:xx and later).
fn trip_start(oday: &str, start: &str) -> Option<DateTime<Utc>> {
    let mut date = NaiveDate::parse_from_str(oday, "%Y-%m-%d").ok()?;
    let time = NaiveTime::parse_from_str(start, "%H:%M").ok()?;
    if time < NaiveTime::from_hms_opt(4, 0, 0)? {
        date = date.succ_opt()?;
    }
    Helsinki.from_local_datetime(&date.and_time(time)).earliest().map(|t| t.with_timezone(&Utc))
}

fn meters(lat1: f64, lon1: f64, lat2: f64, lon2: f64) -> f64 {
    let dy = (lat2 - lat1) * 110_540.0;
    let dx = (lon2 - lon1) * 111_320.0 * lat1.to_radians().cos();
    (dx * dx + dy * dy).sqrt()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn finds_trip_from_recorded_sample() {
        // From data/samples: unit 139+111 on 31M2 westbound, start 16:27 on 2026-12-20.
        let s = Schedule::load().unwrap();
        let trip = s.trip("31M2", "2", "16:27", "2026-12-20").expect("trip in timetable");
        assert_eq!(trip.stops.first().unwrap().0, "Mellunmäki");
        assert_eq!(trip.stops.last().unwrap().0, "Tapiola");
        assert_eq!(trip.at(0).to_rfc3339(), "2026-12-20T14:27:00+00:00"); // 16:27 Helsinki (UTC+2)
    }

    #[test]
    fn after_midnight_start_is_next_day() {
        assert_eq!(trip_start("2026-12-20", "00:15").unwrap().to_rfc3339(), "2026-12-20T22:15:00+00:00");
    }

    #[test]
    fn stopped_at_station() {
        let s = Schedule::load().unwrap();
        let trip = s.trip("31M2", "2", "16:27", "2026-12-20").unwrap();
        let (lat, lon) = s.stations["Kamppi"];
        let (i, _) = s.stop_at(&trip, lat + 0.0005, lon).unwrap();
        assert_eq!(trip.stops[i].0, "Kamppi");
        assert!(s.stop_at(&trip, 60.30, 25.30).is_none());
    }
}
