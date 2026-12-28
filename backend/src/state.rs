//! In-memory live state: latest update per unit, grouped into trains.

use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::{DateTime, Utc};
use serde::Serialize;
use tokio::sync::RwLock;

use crate::alerts::Alert;
use crate::releases::AppRelease;
use crate::hfp::{model_for, Update};
use crate::schedule::{meters, Schedule};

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
/// A unit counts as standing still while it stays within this distance.
const STILL_RADIUS_M: f64 = 50.0;
/// A reported position that moves less than this counts as unchanged (held).
const HELD_RADIUS_M: f64 = 1.0;
/// A train that has stood still this long and is not in service (no shift, or
/// its trip is not running now by the timetable) is a ghost: units keep
/// sending their last trip after service ends, so they are never dropped as stale.
const GHOST_AFTER: Duration = Duration::from_secs(20 * 60);
/// A trip counts as running from this long before its departure ...
const TRIP_EARLY_S: i64 = 15 * 60;
/// ... until this long after its scheduled arrival at the end of the line.
const TRIP_LATE_S: i64 = 30 * 60;
/// Trains on the same line and direction, sharing a shift, within this distance
/// are one coupled train. The feed sometimes gives one unit of a pair the wrong
/// trip (seen 2026-12-21: unit 215 on the 15:45 trip, its pair 221 on the 10:15
/// one), which would otherwise split the pair into two trains with the same shift.
const COUPLED_WITHIN_M: f64 = 500.0;

struct VehicleState {
    update: Update,
    /// Last shift number (HFP `line`) seen for this unit; most messages omit it.
    shift: Option<u32>,
    /// When a message last carried the shift for this unit.
    shift_seen: Option<Instant>,
    seen: Instant,
    /// Where the unit has been standing since `still_since` (it moved less than STILL_RADIUS_M).
    still_at: Option<(f64, f64)>,
    still_since: Instant,
    /// When the reported position last changed. The feed repeats a position for
    /// 2–7 s while a train runs, and freezes it for the whole of a station stop.
    held_since: Instant,
}

/// Units shown as one train, with the unit whose trip the train is shown on.
struct Group<'a> {
    members: Vec<&'a VehicleState>,
    lead: &'a VehicleState,
}

impl Group<'_> {
    fn newest(&self) -> &VehicleState {
        self.members.iter().max_by_key(|s| s.seen).unwrap()
    }

    fn position(&self) -> Option<(f64, f64)> {
        let u = &self.newest().update;
        u.lat.zip(u.lon)
    }

    /// The shift most recently reported by any unit of the train, with when.
    fn shift(&self) -> Option<(u32, Instant)> {
        self.members.iter().filter_map(|s| s.shift.zip(s.shift_seen)).max_by_key(|(_, t)| *t)
    }
}

#[derive(Clone)]
pub struct AppState {
    vehicles: Arc<RwLock<HashMap<u32, VehicleState>>>,
    /// Swapped whole when the nightly refresh brings a new timetable.
    schedule: Arc<RwLock<Arc<Schedule>>>,
    progress: Arc<RwLock<HashMap<TripKey, Progress>>>,
    alerts: Arc<RwLock<Vec<Alert>>>,
    app_release: Arc<RwLock<Option<AppRelease>>>,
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
    /// First station of the trip, from the timetable. The line number does not
    /// tell it: some M1 trips start at Mellunmäki. None when the trip is not in
    /// the timetable.
    pub from: Option<String>,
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
    /// Seconds the reported position has not changed. Over about 8 s means the
    /// train is standing (at a station); a running train's position changes
    /// every 2–7 s (live sample of 2026-12-28).
    pub held_secs: u64,
}

#[derive(Serialize)]
pub struct Snapshot {
    pub generated_at: String,
    pub trains: Vec<Train>,
    /// HSL disruption notices for the metro, in Finnish.
    pub alerts: Vec<Alert>,
    /// The commit this backend was built from, shown in the app.
    pub backend: &'static str,
    /// The newest app release on GitHub, so the app can offer the update.
    pub app: Option<AppRelease>,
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
            app_release: Default::default(),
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

    pub async fn set_app_release(&self, release: AppRelease) {
        *self.app_release.write().await = Some(release);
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
        self.apply_at(u, Instant::now()).await;
    }

    async fn apply_at(&self, u: Update, now: Instant) {
        if u.shift.is_some() {
            *self.last_shift_seen.write().await = Some(now);
        }
        self.track_delay(&u).await;
        let mut v = self.vehicles.write().await;
        let prev = v.get(&u.veh);
        let shift = u.shift.or_else(|| prev.and_then(|s| s.shift));
        let shift_seen = if u.shift.is_some() { Some(now) } else { prev.and_then(|s| s.shift_seen) };
        let (still_at, still_since) = match (u.lat.zip(u.lon), prev) {
            (Some(p), Some(s)) => match s.still_at {
                Some(a) if meters(a.0, a.1, p.0, p.1) < STILL_RADIUS_M => (Some(a), s.still_since),
                _ => (Some(p), now),
            },
            (None, Some(s)) => (s.still_at, s.still_since),
            (p, None) => (p, now),
        };
        let moved = match (u.lat.zip(u.lon), prev.and_then(|s| s.update.lat.zip(s.update.lon))) {
            (Some(p), Some(q)) => meters(p.0, p.1, q.0, q.1) >= HELD_RADIUS_M,
            _ => true,
        };
        let held_since = match prev {
            Some(s) if !moved => s.held_since,
            _ => now,
        };
        v.insert(u.veh, VehicleState { update: u, shift, shift_seen, seen: now, still_at, still_since, held_since });
    }

    /// How many seconds `now` lies outside the time the trip runs by the
    /// timetable (0 = running now). Trips not in the timetable get i64::MAX.
    fn off_schedule(schedule: &Schedule, key: &TripKey, now: DateTime<Utc>) -> i64 {
        let Some(trip) = schedule.trip(&key.0, &key.1, &key.2, &key.3) else { return i64::MAX };
        let from = trip.at(0) - chrono::Duration::seconds(TRIP_EARLY_S);
        let to = trip.at(trip.stops.len() - 1) + chrono::Duration::seconds(TRIP_LATE_S);
        if now < from {
            (from - now).num_seconds()
        } else if now > to {
            (now - to).num_seconds()
        } else {
            0
        }
    }

    pub async fn snapshot(&self) -> Snapshot {
        self.snapshot_at(Instant::now(), Utc::now()).await
    }

    async fn snapshot_at(&self, now: Instant, utc_now: DateTime<Utc>) -> Snapshot {
        let mut vehicles = self.vehicles.write().await;
        vehicles.retain(|_, s| now.duration_since(s.seen) < STALE_AFTER);
        let mut progress = self.progress.write().await;
        progress.retain(|k, _| vehicles.values().any(|s| &trip_key(&s.update) == k));
        let schedule = self.schedule.read().await.clone();

        // Coupled units share route, direction, trip start and operating day.
        let mut by_trip: BTreeMap<(String, String, String, String), Vec<&VehicleState>> = BTreeMap::new();
        for s in vehicles.values() {
            let u = &s.update;
            by_trip.entry((u.route.clone(), u.dir.clone(), u.start.clone(), u.oday.clone())).or_default().push(s);
        }
        let mut groups: Vec<Group> = by_trip
            .into_values()
            .map(|members| {
                let lead = *members.iter().max_by_key(|s| s.seen).unwrap();
                Group { members, lead }
            })
            .collect();

        // How plausible a group's trip is now: running by the timetable first, then the smallest delay.
        let plausibility = |g: &Group| {
            let key = trip_key(&g.lead.update);
            let delay = Self::current_delay(&schedule, &key, progress.get(&key), utc_now);
            (Self::off_schedule(&schedule, &key, utc_now), delay.map_or(i64::MAX, i64::abs))
        };

        // Join the halves of a coupled train that the feed put on different trips,
        // keeping the more plausible trip.
        let mut i = 0;
        while i < groups.len() {
            let mut j = i + 1;
            while j < groups.len() {
                let (a, b) = (&groups[i], &groups[j]);
                let same_train = a.lead.update.route == b.lead.update.route
                    && a.lead.update.dir == b.lead.update.dir
                    && matches!((a.shift(), b.shift()), (Some((x, _)), Some((y, _))) if x == y)
                    && matches!((a.position(), b.position()),
                        (Some(p), Some(q)) if meters(p.0, p.1, q.0, q.1) < COUPLED_WITHIN_M);
                if same_train {
                    let b = groups.remove(j);
                    let a = &mut groups[i];
                    if plausibility(&b) < plausibility(a) {
                        a.lead = b.lead;
                    }
                    a.members.extend(b.members);
                } else {
                    j += 1;
                }
            }
            i += 1;
        }

        // Drop ghosts: standing still for a long time and not in service.
        groups.retain(|g| {
            let standing = g.members.iter().all(|s| now.duration_since(s.still_since) >= GHOST_AFTER);
            let in_service = g.shift().is_some() && Self::off_schedule(&schedule, &trip_key(&g.lead.update), utc_now) == 0;
            !standing || in_service
        });

        // A shift belongs to one train: if two separate trains claim it, the one
        // that reported it last keeps it (the other unit has moved on to other work).
        let mut owner: HashMap<u32, (usize, Instant)> = HashMap::new();
        for (i, g) in groups.iter().enumerate() {
            if let Some((shift, at)) = g.shift() {
                let e = owner.entry(shift).or_insert((i, at));
                if at > e.1 {
                    *e = (i, at);
                }
            }
        }

        let mut trains: Vec<Train> = groups
            .into_iter()
            .enumerate()
            .map(|(i, mut g)| {
                g.members.sort_by_key(|s| s.update.veh);
                let units: Vec<u32> = g.members.iter().map(|s| s.update.veh).collect();
                let shift = g.shift().map(|(n, _)| n).filter(|n| owner.get(n).is_some_and(|o| o.0 == i));
                let newest_unit = g.newest();
                let held_secs = now.duration_since(newest_unit.held_since).as_secs();
                let newest = &newest_unit.update;
                let lead = &g.lead.update;
                let key = trip_key(lead);
                Train {
                    delay: Self::current_delay(&schedule, &key, progress.get(&key), utc_now),
                    from: schedule
                        .trip(&key.0, &key.1, &key.2, &key.3)
                        .and_then(|t| t.stops.first().map(|(station, _)| station.clone())),
                    model: model_for(units[0]),
                    shift,
                    units,
                    route: lead.route.clone(),
                    direction: lead.dir.clone(),
                    headsign: lead.headsign.clone(),
                    start: lead.start.clone(),
                    lat: newest.lat,
                    lon: newest.lon,
                    speed: newest.speed,
                    heading: newest.heading,
                    last_seen: newest.tst.clone(),
                    held_secs,
                }
            })
            .collect();
        trains.sort_by(|a, b| (a.shift.is_none(), a.shift, &a.units).cmp(&(b.shift.is_none(), b.shift, &b.units)));

        Snapshot {
            generated_at: utc_now.to_rfc3339(),
            trains,
            alerts: self.alerts.read().await.clone(),
            backend: env!("METROTUTKA_COMMIT"),
            app: self.app_release.read().await.clone(),
        }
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

    fn unit(veh: u32, start: &str, shift: Option<u32>, lat: f64, lon: f64) -> Update {
        Update {
            veh,
            route: "M2".into(),
            route_id: "31M2".into(),
            dir: "1".into(),
            headsign: "Mellunmäki".into(),
            start: start.into(),
            oday: "2026-12-21".into(),
            lat: Some(lat),
            lon: Some(lon),
            speed: Some(14.0),
            heading: None,
            shift,
            tst: Some("2026-12-21T08:20:00Z".into()),
        }
    }

    /// 10:20 in Helsinki on 2026-12-21.
    fn morning() -> DateTime<Utc> {
        "2026-12-21T08:20:00Z".parse().unwrap()
    }

    /// Seen live on 2026-12-21: one unit of a coupled pair reported the wrong trip,
    /// and the pair showed as two trains, both with shift 8.
    #[tokio::test]
    async fn pair_split_across_trips_is_one_train_on_the_running_trip() {
        let schedule = Schedule::load().unwrap();
        assert!(schedule.trip("31M2", "1", "10:15", "2026-12-21").is_some());
        let state = AppState::new(schedule);
        let t0 = Instant::now();
        state.apply_at(unit(215, "05:15", Some(8), 60.163906, 24.851299), t0).await;
        state.apply_at(unit(221, "10:15", Some(8), 60.163755, 24.852154), t0).await;
        let snap = state.snapshot_at(t0, morning()).await;
        assert_eq!(snap.trains.len(), 1);
        let t = &snap.trains[0];
        assert_eq!((t.units.clone(), t.start.as_str(), t.shift), (vec![215, 221], "10:15", Some(8)));
    }

    #[tokio::test]
    async fn a_shift_shown_on_two_separate_trains_stays_with_the_latest_report() {
        let state = AppState::new(Schedule::load().unwrap());
        let t0 = Instant::now();
        state.apply_at(unit(301, "10:15", Some(8), 60.1638, 24.8520), t0).await;
        state.apply_at(unit(302, "10:22", Some(8), 60.2100, 25.0800), t0 + Duration::from_secs(5)).await;
        let snap = state.snapshot_at(t0 + Duration::from_secs(5), morning()).await;
        let shift = |veh| snap.trains.iter().find(|t| t.units == [veh]).unwrap().shift;
        assert_eq!((shift(301), shift(302)), (None, Some(8)));
    }

    /// Seen live on 2026-12-28: late in the evening M1 trains leave from Mellunmäki.
    #[tokio::test]
    async fn a_train_carries_the_first_station_of_its_trip() {
        let schedule = Schedule::load().unwrap();
        let day = schedule.day("2026-12-21");
        let trip = day
            .trips
            .iter()
            .find(|t| t.route == "M1" && t.direction == "2" && day.patterns[t.pattern][0].0 == "Mellunmäki")
            .expect("an M1 trip from Mellunmäki");
        let state = AppState::new(schedule);
        let t0 = Instant::now();
        let mut u = unit(181, &trip.start, Some(8), 60.2389, 25.1102);
        (u.route, u.route_id, u.dir, u.headsign) = ("M1".into(), "31M1".into(), "2".into(), "Kivenlahti".into());
        state.apply_at(u, t0).await;
        // Not in the timetable: unknown.
        state.apply_at(unit(302, "03:33", Some(9), 60.2100, 25.0800), t0).await;
        let snap = state.snapshot_at(t0, trip.departs.parse().unwrap()).await;
        let from = |veh| snap.trains.iter().find(|t| t.units == [veh]).unwrap().from.clone();
        assert_eq!((from(181), from(302)), (Some("Mellunmäki".into()), None));
    }

    #[tokio::test]
    async fn a_train_parked_out_of_service_disappears() {
        let state = AppState::new(Schedule::load().unwrap());
        let t0 = Instant::now();
        let later = t0 + Duration::from_secs(21 * 60);
        // Parked without a shift: a ghost after 20 minutes.
        state.apply_at(unit(150, "05:15", None, 60.2050, 25.1440), t0).await;
        state.apply_at(unit(150, "05:15", None, 60.2050, 25.1441), later).await;
        // Standing as long, but in service on a running trip: kept.
        state.apply_at(unit(221, "10:15", Some(8), 60.1638, 24.8520), t0).await;
        state.apply_at(unit(221, "10:15", Some(8), 60.1638, 24.8520), later).await;
        // Without a shift but moving: kept.
        state.apply_at(unit(160, "10:07", None, 60.1700, 24.9400), t0).await;
        state.apply_at(unit(160, "10:07", None, 60.1900, 24.9900), later).await;
        let snap = state.snapshot_at(later, morning()).await;
        let mut units: Vec<u32> = snap.trains.iter().flat_map(|t| t.units.clone()).collect();
        units.sort();
        assert_eq!(units, vec![160, 221]);
        // Not yet 20 minutes: still shown.
        let state = AppState::new(Schedule::load().unwrap());
        state.apply_at(unit(150, "05:15", None, 60.2050, 25.1440), t0).await;
        assert_eq!(state.snapshot_at(t0 + Duration::from_secs(60), morning()).await.trains.len(), 1);
    }

    #[tokio::test]
    async fn held_secs_counts_how_long_the_position_has_not_changed() {
        let state = AppState::new(Schedule::load().unwrap());
        let t0 = Instant::now();
        let at = |s| t0 + Duration::from_secs(s);
        // Running: a new position every few seconds, repeated in between.
        state.apply_at(unit(302, "10:22", Some(8), 60.2100, 25.0800), at(0)).await;
        state.apply_at(unit(302, "10:22", Some(8), 60.2100, 25.0800), at(2)).await;
        assert_eq!(state.snapshot_at(at(2), morning()).await.trains[0].held_secs, 2);
        state.apply_at(unit(302, "10:22", Some(8), 60.2104, 25.0805), at(3)).await;
        assert_eq!(state.snapshot_at(at(3), morning()).await.trains[0].held_secs, 0);
        // Stopped at a station: the position is frozen.
        for s in 4..=30 {
            state.apply_at(unit(302, "10:22", Some(8), 60.2104, 25.0805), at(s)).await;
        }
        assert_eq!(state.snapshot_at(at(30), morning()).await.trains[0].held_secs, 27);
        // Leaves: counting starts again.
        state.apply_at(unit(302, "10:22", Some(8), 60.2108, 25.0810), at(31)).await;
        assert_eq!(state.snapshot_at(at(31), morning()).await.trains[0].held_secs, 0);
    }
}