//! The metro timetable, built from HSL GTFS (see `gtfs.rs`). Used to work out
//! how late each train is. A copy is built into the binary as a fallback; the
//! backend refreshes it from HSL every night (see `timetable.rs`).
//!
//! A train's trip is identified from HFP as (route, direction, start, operating day).
//! Its delay is measured when it stops at a station: the time it stopped minus the
//! scheduled arrival there. GTFS metro times are whole minutes, so delays under
//! a minute or so are rounding noise.

use std::collections::{HashMap, HashSet};

use chrono::{DateTime, Duration, NaiveDate, NaiveTime, TimeZone, Utc};
use chrono_tz::Europe::Helsinki;
use anyhow::{bail, ensure};
use serde::{Deserialize, Serialize};

/// Built-in copy, refreshed by hand with `backend build-schedule`.
const BUILT_IN: &str = include_str!("../data/metro_schedule.json");

/// Every station the app draws: a timetable missing one is rejected.
const STATIONS: [&str; 30] = [
    "Kivenlahti", "Espoonlahti", "Soukka", "Kaitaa", "Finnoo", "Matinkylä", "Niittykumpu", "Urheilupuisto",
    "Tapiola", "Aalto-yliopisto", "Keilaniemi", "Koivusaari", "Lauttasaari", "Ruoholahti", "Kamppi",
    "Rautatientori", "Helsingin yliopisto", "Hakaniemi", "Sörnäinen", "Kalasatama", "Kulosaari", "Herttoniemi",
    "Siilitie", "Itäkeskus", "Puotila", "Rastila", "Vuosaari", "Myllypuro", "Kontula", "Mellunmäki",
];

/// A train within this distance of a station centre counts as at the station.
/// Stopped trains were within 223 m of the station centre at worst on live data.
pub const AT_STATION_M: f64 = 250.0;

/// The timetable as stored on disk (JSON).
#[derive(Serialize, Deserialize)]
pub struct ScheduleData {
    #[serde(default)]
    pub feed_version: String,
    /// First and last operating day covered (YYYY-MM-DD).
    pub valid: [String; 2],
    /// Station name -> [lat, lon].
    pub stations: std::collections::BTreeMap<String, [f64; 2]>,
    /// Stop patterns: (station, seconds after trip start).
    pub patterns: Vec<Vec<(String, i64)>>,
    /// service_id -> operating days.
    pub services: std::collections::BTreeMap<String, Vec<String>>,
    /// (route_id, hfp dir, "HH:MM" start, service_id, pattern index)
    pub trips: Vec<(String, u8, String, String, usize)>,
}

impl ScheduleData {
    /// Reject a timetable that could not be right: missing stations, broken
    /// references, no metro service on `today`, or not covering `today`.
    pub fn check(&self, today: &str) -> anyhow::Result<()> {
        ensure!(self.valid[0].as_str() <= today && today <= self.valid[1].as_str(),
            "covers {} to {}, not {today}", self.valid[0], self.valid[1]);
        for s in STATIONS {
            ensure!(self.stations.contains_key(s), "station {s} missing");
        }
        for p in &self.patterns {
            ensure!(p.len() >= 2, "pattern with fewer than 2 stops");
            ensure!(p.iter().all(|(s, _)| self.stations.contains_key(s)), "pattern with unknown station");
            ensure!(p.windows(2).all(|w| w[0].1 <= w[1].1), "pattern times go backwards");
        }
        ensure!(self.trips.iter().all(|t| t.4 < self.patterns.len()), "trip with unknown pattern");
        for route in ["31M1", "31M2"] {
            for dir in [1, 2] {
                let today_trips = self.trips.iter().filter(|t| {
                    t.0 == route && t.1 == dir && self.services.get(&t.3).is_some_and(|d| d.iter().any(|d| d == today))
                });
                let n = today_trips.count();
                if n < 50 {
                    bail!("only {n} {route} trips in direction {dir} on {today}");
                }
            }
        }
        Ok(())
    }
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

/// The metro timetable of one operating day, as sent to the app.
#[derive(Serialize)]
pub struct DayTimetable {
    pub day: String,
    /// Stop patterns: (station, seconds after the trip's departure).
    pub patterns: Vec<Vec<(String, i64)>>,
    pub trips: Vec<DayTrip>,
}

#[derive(Serialize)]
pub struct DayTrip {
    /// `M1` or `M2`, as in the live feed.
    pub route: String,
    /// HFP direction: 1 eastbound, 2 westbound.
    pub direction: String,
    pub headsign: String,
    /// Scheduled start, "HH:MM" as in HFP (matches a live train's `start`).
    pub start: String,
    /// Departure from the first station (UTC).
    pub departs: String,
    pub pattern: usize,
}

/// The operating day at a moment: trips before 04:00 belong to the previous day.
pub fn operating_day(now: DateTime<Utc>) -> String {
    (now.with_timezone(&Helsinki) - Duration::hours(4)).format("%Y-%m-%d").to_string()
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
    /// The built-in copy.
    pub fn built_in() -> anyhow::Result<ScheduleData> {
        Ok(serde_json::from_str(BUILT_IN)?)
    }

    #[cfg(test)]
    pub fn load() -> anyhow::Result<Self> {
        Ok(Self::from(Self::built_in()?))
    }
}

impl From<ScheduleData> for Schedule {
    fn from(raw: ScheduleData) -> Self {
        let mut trips: HashMap<_, Vec<_>> = HashMap::new();
        for (route, dir, start, service, pattern) in raw.trips {
            trips.entry((route, dir, start)).or_default().push((service, pattern));
        }
        let runs = raw
            .services
            .into_iter()
            .flat_map(|(s, days)| days.into_iter().map(move |d| (s.clone(), d)))
            .collect();
        Self {
            valid: (raw.valid[0].clone(), raw.valid[1].clone()),
            stations: raw.stations.into_iter().map(|(k, [a, b])| (k, (a, b))).collect(),
            patterns: raw.patterns,
            runs,
            trips,
        }
    }
}

impl Schedule {
    /// Whether the timetable covers this operating day.
    pub fn covers(&self, day: &str) -> bool {
        self.valid.0.as_str() <= day && day <= self.valid.1.as_str()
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

    /// Every metro trip on an operating day, for the app's timetable arrivals.
    /// The app works out times for the user's station itself, so the user's
    /// location never reaches the backend.
    pub fn day(&self, oday: &str) -> DayTimetable {
        let mut trips: Vec<DayTrip> = self
            .trips
            .iter()
            .flat_map(|((route_id, dir, start), runs)| {
                runs.iter()
                    .filter(|(service, _)| self.runs.contains(&(service.clone(), oday.to_string())))
                    .filter_map(move |(_, pattern)| {
                        Some(DayTrip {
                            route: route_id.trim_start_matches("31").trim_end_matches('B').to_string(),
                            direction: dir.to_string(),
                            headsign: self.patterns[*pattern].last()?.0.clone(),
                            start: start.clone(),
                            departs: trip_start(oday, start)?.to_rfc3339(),
                            pattern: *pattern,
                        })
                    })
            })
            .collect();
        trips.sort_by(|a, b| a.departs.cmp(&b.departs));
        DayTimetable { day: oday.to_string(), patterns: self.patterns.clone(), trips }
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

pub(crate) fn meters(lat1: f64, lon1: f64, lat2: f64, lon2: f64) -> f64 {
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
    fn built_in_copy_passes_check() {
        Schedule::built_in().unwrap().check("2026-12-20").unwrap();
    }

    #[test]
    fn check_rejects_bad_timetables() {
        let s = Schedule::built_in().unwrap();
        assert!(s.check("2030-01-01").is_err(), "outside its dates");
        let mut no_m2 = Schedule::built_in().unwrap();
        no_m2.trips.retain(|t| t.0 != "31M2");
        assert!(no_m2.check("2026-12-20").is_err(), "no M2 trips");
        let mut no_station = Schedule::built_in().unwrap();
        no_station.stations.remove("Kamppi");
        assert!(no_station.check("2026-12-20").is_err(), "station missing");
    }

    #[test]
    fn day_timetable_lists_trips_in_order() {
        let s = Schedule::load().unwrap();
        let d = s.day("2026-12-20");
        assert_eq!(d.trips.len(), 383); // Sunday service
        assert!(d.trips.windows(2).all(|w| w[0].departs <= w[1].departs));
        let t = d.trips.iter().find(|t| t.route == "M2" && t.direction == "2" && t.start == "16:27").unwrap();
        assert_eq!(t.headsign, "Tapiola");
        assert_eq!(t.departs, "2026-12-20T14:27:00+00:00");
        assert_eq!(operating_day("2026-12-20T23:30:00Z".parse().unwrap()), "2026-12-20"); // 01:30 Helsinki
        assert_eq!(operating_day("2026-12-21T03:00:00Z".parse().unwrap()), "2026-12-21"); // 05:00 Helsinki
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
