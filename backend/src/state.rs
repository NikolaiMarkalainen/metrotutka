//! In-memory live state: latest update per unit, grouped into trains,
//! plus the hand-collected (day type, line) -> shift mapping table.

use std::collections::{BTreeMap, HashMap};
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::{Datelike, NaiveDate, Utc, Weekday};
use serde::{Deserialize, Serialize};
use tokio::sync::RwLock;

use crate::hfp::{model_for, Update};

/// Units not heard from for this long are dropped.
const STALE_AFTER: Duration = Duration::from_secs(120);

struct VehicleState {
    update: Update,
    /// Last `line` value seen for this unit (most messages omit it).
    line: Option<u32>,
    seen: Instant,
}

#[derive(Clone)]
pub struct AppState {
    vehicles: Arc<RwLock<HashMap<u32, VehicleState>>>,
    mappings: Arc<RwLock<BTreeMap<String, u32>>>,
    mappings_path: PathBuf,
    pub last_line_seen: Arc<RwLock<Option<Instant>>>,
}

#[derive(Serialize, Clone)]
pub struct Train {
    pub units: Vec<u32>,
    pub model: &'static str,
    pub route: String,
    pub direction: String,
    pub headsign: String,
    pub start: String,
    pub day_type: String,
    pub line: Option<u32>,
    pub shift: Option<u32>,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub speed: Option<f64>,
    pub heading: Option<i32>,
    pub next_stop_id: Option<String>,
    pub last_seen: Option<String>,
}

#[derive(Serialize)]
pub struct Snapshot {
    pub generated_at: String,
    pub trains: Vec<Train>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Mapping {
    /// Finnish weekday abbreviation as used in HSL GTFS: Ma Ti Ke To Pe La Su.
    pub day_type: String,
    pub line: u32,
    pub shift: u32,
}

pub const DAY_TYPES: [&str; 7] = ["Ma", "Ti", "Ke", "To", "Pe", "La", "Su"];

/// Day type of an HFP operating day (`oday`, YYYY-MM-DD).
pub fn day_type(oday: &str) -> String {
    let wd = NaiveDate::parse_from_str(oday, "%Y-%m-%d")
        .map(|d| d.weekday())
        .unwrap_or_else(|_| Utc::now().weekday());
    match wd {
        Weekday::Mon => "Ma",
        Weekday::Tue => "Ti",
        Weekday::Wed => "Ke",
        Weekday::Thu => "To",
        Weekday::Fri => "Pe",
        Weekday::Sat => "La",
        Weekday::Sun => "Su",
    }
    .to_string()
}

fn key(day_type: &str, line: u32) -> String {
    format!("{day_type}:{line}")
}

impl AppState {
    pub async fn load(mappings_path: PathBuf) -> Self {
        let mappings = match tokio::fs::read(&mappings_path).await {
            Ok(bytes) => serde_json::from_slice::<Vec<Mapping>>(&bytes)
                .map(|v| v.into_iter().map(|m| (key(&m.day_type, m.line), m.shift)).collect())
                .unwrap_or_else(|e| {
                    tracing::warn!("ignoring unreadable {}: {e}", mappings_path.display());
                    BTreeMap::new()
                }),
            Err(_) => BTreeMap::new(),
        };
        tracing::info!("loaded {} shift mappings", mappings.len());
        Self {
            vehicles: Default::default(),
            mappings: Arc::new(RwLock::new(mappings)),
            mappings_path,
            last_line_seen: Default::default(),
        }
    }

    pub async fn apply(&self, u: Update) {
        let now = Instant::now();
        if u.line.is_some() {
            *self.last_line_seen.write().await = Some(now);
        }
        let mut v = self.vehicles.write().await;
        let line = u.line.or_else(|| v.get(&u.veh).and_then(|s| s.line));
        v.insert(u.veh, VehicleState { update: u, line, seen: now });
    }

    pub async fn snapshot(&self) -> Snapshot {
        let now = Instant::now();
        let mut vehicles = self.vehicles.write().await;
        vehicles.retain(|_, s| now.duration_since(s.seen) < STALE_AFTER);
        let mappings = self.mappings.read().await;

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
                let line = members.iter().find_map(|s| s.line);
                let dt = day_type(&u.oday);
                let shift = line.and_then(|l| mappings.get(&key(&dt, l)).copied());
                let units: Vec<u32> = members.iter().map(|s| s.update.veh).collect();
                Train {
                    model: model_for(units[0]),
                    units,
                    route: u.route.clone(),
                    direction: u.dir.clone(),
                    headsign: u.headsign.clone(),
                    start: u.start.clone(),
                    day_type: dt,
                    line,
                    shift,
                    lat: u.lat,
                    lon: u.lon,
                    speed: u.speed,
                    heading: u.heading,
                    next_stop_id: u.next_stop.clone(),
                    last_seen: u.tst.clone(),
                }
            })
            .collect();
        trains.sort_by(|a, b| (a.shift, a.line, &a.units).cmp(&(b.shift, b.line, &b.units)));

        Snapshot { generated_at: Utc::now().to_rfc3339(), trains }
    }

    pub async fn mappings(&self) -> Vec<Mapping> {
        self.mappings
            .read()
            .await
            .iter()
            .filter_map(|(k, shift)| {
                let (dt, line) = k.split_once(':')?;
                Some(Mapping { day_type: dt.to_string(), line: line.parse().ok()?, shift: *shift })
            })
            .collect()
    }

    pub async fn set_mapping(&self, m: Mapping) -> anyhow::Result<()> {
        anyhow::ensure!(DAY_TYPES.contains(&m.day_type.as_str()), "day_type must be one of {DAY_TYPES:?}");
        self.mappings.write().await.insert(key(&m.day_type, m.line), m.shift);
        let all = self.mappings().await;
        if let Some(dir) = self.mappings_path.parent() {
            tokio::fs::create_dir_all(dir).await?;
        }
        let tmp = self.mappings_path.with_extension("json.tmp");
        tokio::fs::write(&tmp, serde_json::to_vec_pretty(&all)?).await?;
        tokio::fs::rename(&tmp, &self.mappings_path).await?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn day_types() {
        assert_eq!(day_type("2026-12-20"), "Su");
        assert_eq!(day_type("2026-12-21"), "Ma");
    }
}
