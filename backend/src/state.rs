//! In-memory live state: latest update per unit, grouped into trains.

use std::collections::{BTreeMap, HashMap};
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::Utc;
use serde::Serialize;
use tokio::sync::RwLock;

use crate::hfp::{model_for, Update};

/// Units not heard from for this long are dropped.
const STALE_AFTER: Duration = Duration::from_secs(120);

struct VehicleState {
    update: Update,
    /// Last shift number (HFP `line`) seen for this unit; most messages omit it.
    shift: Option<u32>,
    seen: Instant,
}

#[derive(Clone, Default)]
pub struct AppState {
    vehicles: Arc<RwLock<HashMap<u32, VehicleState>>>,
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
}

#[derive(Serialize)]
pub struct Snapshot {
    pub generated_at: String,
    pub trains: Vec<Train>,
}

impl AppState {
    pub async fn apply(&self, u: Update) {
        let now = Instant::now();
        if u.shift.is_some() {
            *self.last_shift_seen.write().await = Some(now);
        }
        let mut v = self.vehicles.write().await;
        let shift = u.shift.or_else(|| v.get(&u.veh).and_then(|s| s.shift));
        v.insert(u.veh, VehicleState { update: u, shift, seen: now });
    }

    pub async fn snapshot(&self) -> Snapshot {
        let now = Instant::now();
        let mut vehicles = self.vehicles.write().await;
        vehicles.retain(|_, s| now.duration_since(s.seen) < STALE_AFTER);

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
                Train {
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

        Snapshot { generated_at: Utc::now().to_rfc3339(), trains }
    }
}
