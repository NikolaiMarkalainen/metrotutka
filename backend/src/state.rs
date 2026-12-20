//! In-memory live state: latest update per unit, grouped into trains.

use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::{DateTime, Utc};
use serde::Serialize;
use tokio::sync::RwLock;

use crate::alerts::Alert;
use crate::hfp::{model_for, Update};
use crate::schedule::Schedule;

/// A trip: (route id, direction, start, operating day). Coupled units share it.
type TripKey = (String, String, String, String);

/// How far along its timetable a trip is: the last station it passed and how late it was there.
#[derive(Default)]
struct Progress {
    stop: Option<usize>,
    delay_s: Option<i64>,
    /// The station the train is at now: (stop index, closest distance so far, delay at that moment).
    near: Option<(usize, f64, i64)>,
}

impl Progress {
    /// The train has left the station it was at: its delay there is final.
    fn settle(&mut self) {
        if let Some((i, _, delay)) = self.near.take() {
            self.stop = Some(i);
            self.delay_s = Some(delay);
        }
    }
}

/// Units not heard from for this long are dropped.
const STALE_AFTER: Duration = Duration::from_secs(120);

struct VehicleState {
    update: Update,
    /// Last shift number (HFP `line`) seen for this unit; most messages omit it.
    shift: Option<u32>,
    seen: Instant,
}

#[derive(Clone)]
pub struct AppState {
    vehicles: Arc<RwLock<HashMap<u32, VehicleState>>>,
    /// Swapped whole when the nightly refresh brings a new timetable.
    schedule: Arc<RwLock<Arc<Schedule>>>,
    progress: Arc<RwLock<HashMap<TripKey, Progress>>>,
    alerts: Arc<RwLock<Vec<Alert>>>,
    /// When a message last carried the shift number, to detect feed changes.
    pub last_shift_seen: Arc<RwLock<Option<Instant>>>,
}

#[derive(Serialize, Clone)]
pub struct Train {
    pub units: Vec<u32>,
    pub model: &'static str,
    pub route: String,
    pub direction: String,
    pub headsign: String,
    pub start: String,
    /// Shift number (vuoronumero): the HFP `line` field.
    pub shift: Option<u32>,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub speed: Option<f64>,
    pub heading: Option<i32>,
    pub last_seen: Option<String>,
    /// Seconds behind the timetable (negative = early). None when the trip is not in the timetable.
    pub delay: Option<i64>,
}

#[derive(Serialize)]
pub struct Snapshot {
    pub generated_at: String,
    pub trains: Vec<Train>,
    /// HSL disruption notices for the metro, in Finnish.
    pub alerts: Vec<Alert>,
}

fn trip_key(u: &Update) -> TripKey {
    (u.route_id.clone(), u.dir.clone(), u.start.clone(), u.oday.clone())
}

impl AppState {
    pub fn new(schedule: Schedule) -> Self {
        Self {
            vehicles: Default::default(),
            schedule: Arc::new(RwLock::new(Arc::new(schedule))),
            progress: Default::default(),
            alerts: Default::default(),
            last_shift_seen: Default::default(),
        }
    }

    /// Switch to a new timetable. Delay progress is cleared, as stop indices may differ.
    pub async fn set_schedule(&self, schedule: Schedule) {
        *self.schedule.write().await = Arc::new(schedule);
        self.progress.write().await.clear();
    }

    /// Today's metro timetable (the current operating day).
    pub async fn timetable_today(&self) -> crate::schedule::DayTimetable {
        let day = crate::schedule::operating_day(Utc::now());
        self.schedule.read().await.day(&day)
    }

    pub async fn schedule_covers(&self, day: &str) -> bool {
        self.schedule.read().await.covers(day)
    }

    pub async fn set_alerts(&self, alerts: Vec<Alert>) {
        *self.alerts.write().await = alerts;
    }

    /// Measure the delay at each station of the trip: the moment the train is
    /// closest to the station minus the scheduled arrival there. Reported speed
    /// is no use for spotting stops (underground it rarely drops below 2 m/s),
    /// so closest approach stands in for the stop. The origin is skipped, as
    /// trains wait there before departure.
    async fn track_delay(&self, u: &Update) {
        let (Some(lat), Some(lon)) = (u.lat, u.lon) else { return };
        let Some(t) = u.tst.as_deref().and_then(|t| DateTime::parse_from_rfc3339(t).ok()) else { return };
        let schedule = self.schedule.read().await.clone();
        let Some(trip) = schedule.trip(&u.route_id, &u.dir, &u.start, &u.oday) else { return };
        let mut progress = self.progress.write().await;
        let p = progress.entry(trip_key(u)).or_default();
        let Some((i, dist)) = schedule.stop_at(&trip, lat, lon) else {
            p.settle(); // between stations
            return;
        };
        if i == 0 || p.stop.is_some_and(|s| i <= s) {
            return;
        }
        let delay = (t.with_timezone(&Utc) - trip.at(i)).num_seconds();
        match p.near {
            Some((n, best, _)) if n == i => {
                if dist < best {
                    p.near = Some((i, dist, delay));
                }
            }
            Some((n, _, _)) if n > i => {} // a late message from the station before
            _ => {
                p.settle();
                p.near = Some((i, dist, delay));
            }
        }
    }

    /// The delay to show now: the last measured one, raised while the train is
    /// overdue at its next station (so a train stuck between stations shows as late).
    /// None until the train has passed a station: before that we do
    /// not know which station it is heading for (for example right after a restart).
    fn current_delay(schedule: &Schedule, key: &TripKey, p: Option<&Progress>, now: DateTime<Utc>) -> Option<i64> {
        let p = p?;
        let (stop, delay) = (p.stop?, p.delay_s?);
        let trip = schedule.trip(&key.0, &key.1, &key.2, &key.3)?;
        let next = stop + 1;
        let overdue = (next < trip.stops.len()).then(|| (now - trip.at(next)).num_seconds());
        Some(overdue.map_or(delay, |o| delay.max(o)))
    }

    pub async fn apply(&self, u: Update) {
        let now = Instant::now();
        if u.shift.is_some() {
            *self.last_shift_seen.write().await = Some(now);
        }
        self.track_delay(&u).await;
        let mut v = self.vehicles.write().await;
        let shift = u.shift.or_else(|| v.get(&u.veh).and_then(|s| s.shift));
        v.insert(u.veh, VehicleState { update: u, shift, seen: now });
    }

    pub async fn snapshot(&self) -> Snapshot {
        let now = Instant::now();
        let mut vehicles = self.vehicles.write().await;
        vehicles.retain(|_, s| now.duration_since(s.seen) < STALE_AFTER);
        let mut progress = self.progress.write().await;
        progress.retain(|k, _| vehicles.values().any(|s| &trip_key(&s.update) == k));
        let utc_now = Utc::now();
        let schedule = self.schedule.read().await.clone();

        // Coupled units share route, direction, trip start and operating day.
        let mut groups: BTreeMap<(String, String, String, String), Vec<&VehicleState>> = BTreeMap::new();
        for s in vehicles.values() {
            let u = &s.update;
            groups
                .entry((u.route.clone(), u.dir.clone(), u.start.clone(), u.oday.clone()))
                .or_default()
                .push(s);
        }

        let mut trains: Vec<Train> = groups
            .into_values()
            .map(|mut members| {
                members.sort_by_key(|s| s.update.veh);
                let newest = members.iter().max_by_key(|s| s.seen).unwrap();
                let u = &newest.update;
                let units: Vec<u32> = members.iter().map(|s| s.update.veh).collect();
                let key = trip_key(u);
                Train {
                    delay: Self::current_delay(&schedule, &key, progress.get(&key), utc_now),
                    model: model_for(units[0]),
                    shift: members.iter().find_map(|s| s.shift),
                    units,
                    route: u.route.clone(),
                    direction: u.dir.clone(),
                    headsign: u.headsign.clone(),
                    start: u.start.clone(),
                    lat: u.lat,
                    lon: u.lon,
                    speed: u.speed,
                    heading: u.heading,
                    last_seen: u.tst.clone(),
                }
            })
            .collect();
        trains.sort_by(|a, b| (a.shift.is_none(), a.shift, &a.units).cmp(&(b.shift.is_none(), b.shift, &b.units)));

        Snapshot { generated_at: utc_now.to_rfc3339(), trains, alerts: self.alerts.read().await.clone() }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Replays the recorded live sample: most trips get a delay, all within ±3 min (an ordinary 8 minutes).
    #[tokio::test]
    async fn sample_gives_plausible_delays() {
        let sample = include_str!("../../data/samples/hfp_metro_2026-12-20_1652-1700.txt");
        let state = AppState::new(Schedule::load().unwrap());
        for line in sample.lines() {
            let Some((topic, payload)) = line.split_once(" | ") else { continue };
            if let Some(u) = crate::hfp::parse(topic, payload.as_bytes()) {
                state.apply(u).await;
            }
        }
        let progress = state.progress.read().await;
        let delays: Vec<i64> = progress.values().filter_map(|p| p.delay_s).collect();
        assert!(delays.len() >= 15, "only {} trips measured", delays.len());
        assert!(delays.iter().all(|d| d.abs() < 180), "{delays:?}");
    }
}
