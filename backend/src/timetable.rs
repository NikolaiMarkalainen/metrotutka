//! Keeps the metro timetable current: every night, download HSL's GTFS release
//! (only if it changed), build the timetable, check it, and only then replace
//! the saved copy and switch the live state to it. The download is deleted
//! afterwards whether it worked or not. On failure the current timetable
//! stays in use.
//!
//! Files in the data directory (`TIMETABLE_DIR`, default `var/`):
//!   metro_schedule.json   the timetable in use (replaced atomically)
//!   gtfs.etag             HSL's version tag of the release it came from
//!   hsl.zip.download      only while downloading and building

use std::path::{Path, PathBuf};
use std::time::Duration;

use anyhow::{bail, Context};
use chrono::{Local, NaiveTime, TimeZone};
use chrono_tz::Europe::Helsinki;
use tokio::io::AsyncWriteExt;

use crate::schedule::{Schedule, ScheduleData};
use crate::state::AppState;

pub const DEFAULT_URL: &str = "https://infopalvelut.storage.hsldev.com/gtfs/hsl.zip";
pub const DEFAULT_DIR: &str = "var";

/// Refresh at this Helsinki time, when the metro is closed or nearly so.
const REFRESH_AT: (u32, u32) = (4, 30);
/// After a failed refresh, try again this much later, at most this many times before waiting for the next night.
const RETRY_AFTER: Duration = Duration::from_secs(3600);
const MAX_RETRIES: u32 = 3;

pub struct Paths {
    pub schedule: PathBuf,
    etag: PathBuf,
    download: PathBuf,
    tmp: PathBuf,
}

impl Paths {
    pub fn new(dir: &Path) -> Self {
        Self {
            schedule: dir.join("metro_schedule.json"),
            etag: dir.join("gtfs.etag"),
            download: dir.join("hsl.zip.download"),
            tmp: dir.join("metro_schedule.json.new"),
        }
    }
}

pub fn today() -> String {
    Local::now().with_timezone(&Helsinki).format("%Y-%m-%d").to_string()
}

/// The timetable to start with: the saved one if it is readable and passes the
/// check, otherwise the built-in copy.
pub fn initial(paths: &Paths) -> anyhow::Result<ScheduleData> {
    let today = today();
    if let Ok(json) = std::fs::read_to_string(&paths.schedule) {
        match serde_json::from_str::<ScheduleData>(&json).map_err(anyhow::Error::from).and_then(|d| d.check(&today).map(|_| d)) {
            Ok(d) => {
                tracing::info!("timetable: saved copy {} ({} to {})", d.feed_version, d.valid[0], d.valid[1]);
                return Ok(d);
            }
            Err(e) => tracing::warn!("timetable: saved copy unusable ({e}); using the built-in one"),
        }
    }
    let d = Schedule::built_in()?;
    tracing::info!("timetable: built-in copy {} ({} to {})", d.feed_version, d.valid[0], d.valid[1]);
    Ok(d)
}

/// Refresh now, then every night; retry a few times after a failure.
pub async fn run(state: AppState, url: String, dir: PathBuf) {
    let paths = Paths::new(&dir);
    let client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(30))
        .read_timeout(Duration::from_secs(120))
        .build()
        .expect("http client");
    let mut failures = 0;
    loop {
        match refresh(&state, &client, &url, &dir, &paths).await {
            Ok(()) => failures = 0,
            Err(e) => {
                failures += 1;
                tracing::error!("timetable refresh failed ({failures}/{}): {e:#}; keeping the current timetable", MAX_RETRIES + 1);
            }
        }
        let wait = if failures > 0 && failures <= MAX_RETRIES { RETRY_AFTER } else { until_next_refresh() };
        if failures > MAX_RETRIES {
            failures = 0;
        }
        tokio::time::sleep(wait).await;
    }
}

async fn refresh(state: &AppState, client: &reqwest::Client, url: &str, dir: &Path, paths: &Paths) -> anyhow::Result<()> {
    tokio::fs::create_dir_all(dir).await.with_context(|| format!("creating {}", dir.display()))?;
    let result = download_and_apply(state, client, url, paths).await;
    // Never leave a download or half-written file behind.
    for p in [&paths.download, &paths.tmp] {
        let _ = tokio::fs::remove_file(p).await;
    }
    result
}

async fn download_and_apply(state: &AppState, client: &reqwest::Client, url: &str, paths: &Paths) -> anyhow::Result<()> {
    // Ask only for a newer release than the one we have saved.
    let mut req = client.get(url);
    if paths.schedule.exists()
        && let Ok(tag) = tokio::fs::read_to_string(&paths.etag).await
    {
        req = req.header(reqwest::header::IF_NONE_MATCH, tag.trim());
    }
    let mut resp = req.send().await?;
    if resp.status() == reqwest::StatusCode::NOT_MODIFIED {
        tracing::info!("timetable: HSL release unchanged");
        warn_if_stale(state).await;
        return Ok(());
    }
    let resp_status = resp.status();
    if !resp_status.is_success() {
        bail!("HSL answered {resp_status}");
    }
    let etag = resp.headers().get(reqwest::header::ETAG).and_then(|v| v.to_str().ok()).map(str::to_string);
    let expected = resp.content_length();

    let mut file = tokio::fs::File::create(&paths.download).await?;
    let mut got: u64 = 0;
    while let Some(chunk) = resp.chunk().await? {
        got += chunk.len() as u64;
        file.write_all(&chunk).await?;
    }
    file.flush().await?;
    drop(file);
    if let Some(n) = expected
        && n != got
    {
        bail!("download incomplete: {got} of {n} bytes");
    }
    tracing::info!("timetable: downloaded {} MB, building", got / 1_000_000);

    let zip = paths.download.clone();
    let data = tokio::task::spawn_blocking(move || crate::gtfs::build(&zip)).await??;
    data.check(&today()).context("new timetable failed the check")?;

    // Write the new copy beside the old one, then swap it in with one rename,
    // so the saved file is always either the old or the new timetable.
    tokio::fs::write(&paths.tmp, serde_json::to_vec(&data)?).await?;
    tokio::fs::File::open(&paths.tmp).await?.sync_all().await?;
    tokio::fs::rename(&paths.tmp, &paths.schedule).await?;
    match etag {
        Some(tag) => tokio::fs::write(&paths.etag, tag).await?,
        None => {
            let _ = tokio::fs::remove_file(&paths.etag).await;
        }
    }
    tracing::info!(
        "timetable: now using {} ({} to {}, {} trips)",
        data.feed_version,
        data.valid[0],
        data.valid[1],
        data.trips.len()
    );
    state.set_schedule(Schedule::from(data)).await;
    Ok(())
}

async fn warn_if_stale(state: &AppState) {
    let today = today();
    if !state.schedule_covers(&today).await {
        tracing::warn!("timetable does not cover {today} and HSL has no newer release: delays are unavailable");
    }
}

/// Time until the next REFRESH_AT in Helsinki.
fn until_next_refresh() -> Duration {
    let now = Local::now().with_timezone(&Helsinki);
    let at = NaiveTime::from_hms_opt(REFRESH_AT.0, REFRESH_AT.1, 0).unwrap();
    let mut date = now.date_naive();
    if now.time() >= at {
        date = date.succ_opt().unwrap();
    }
    let next = Helsinki.from_local_datetime(&date.and_time(at)).earliest().unwrap_or(now + chrono::Duration::days(1));
    (next - now).to_std().unwrap_or(Duration::from_secs(3600))
}
