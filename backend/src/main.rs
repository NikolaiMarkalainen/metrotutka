//! Metrotutka backend: subscribes to HSL's public HFP metro feed and serves
//! a live snapshot of trains (model, units, shift, location) to the app.
//! The HSL feed needs no API key; nothing secret is configured here.

mod alerts;
mod gtfs;
mod guard;
mod hfp;
mod releases;
mod schedule;
mod state;
mod timetable;

use std::{env, net::SocketAddr, path::PathBuf, time::Duration};

use axum::{
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        State,
    },
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use rumqttc::{AsyncClient, Event, MqttOptions, Packet, QoS, Transport};
use state::AppState;

const TOPIC: &str = "/hfp/v2/journey/ongoing/vp/metro/#";

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .init();

    // `backend build-schedule <hsl.zip> <out.json>`: refresh the built-in timetable copy by hand.
    let args: Vec<String> = env::args().collect();
    if args.get(1).map(String::as_str) == Some("build-schedule") {
        let (Some(zip), Some(out)) = (args.get(2), args.get(3)) else {
            anyhow::bail!("usage: backend build-schedule <hsl.zip> <out.json>");
        };
        let data = gtfs::build(std::path::Path::new(zip))?;
        data.check(&timetable::today())?;
        std::fs::write(out, serde_json::to_vec(&data)?)?;
        println!("wrote {out}: {} trips, {} patterns, valid {} to {}", data.trips.len(), data.patterns.len(), data.valid[0], data.valid[1]);
        return Ok(());
    }

    let bind: SocketAddr = env::var("BIND_ADDR").unwrap_or_else(|_| "0.0.0.0:8080".into()).parse()?;
    let mqtt_host = env::var("HFP_HOST").unwrap_or_else(|_| "mqtt.hsl.fi".into());
    let mqtt_port: u16 = env::var("HFP_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(8883);

    let alerts_url = env::var("ALERTS_URL").unwrap_or_else(|_| alerts::DEFAULT_URL.into());

    let timetable_url = env::var("TIMETABLE_URL").unwrap_or_else(|_| timetable::DEFAULT_URL.into());
    let timetable_dir = PathBuf::from(env::var("TIMETABLE_DIR").unwrap_or_else(|_| timetable::DEFAULT_DIR.into()));

    let schedule = timetable::initial(&timetable::Paths::new(&timetable_dir))?;
    let state = AppState::new(schedule::Schedule::from(schedule));
    tokio::spawn(timetable::run(state.clone(), timetable_url, timetable_dir));
    tokio::spawn(run_feed(state.clone(), mqtt_host, mqtt_port));
    tokio::spawn(alerts::run(state.clone(), alerts_url));
    let releases_url = env::var("RELEASES_URL").unwrap_or_else(|_| releases::DEFAULT_URL.into());
    tokio::spawn(releases::run(state.clone(), releases_url));
    tokio::spawn(watch_shift_field(state.clone()));

    let guard = guard::Guard::new(
        env::var("APP_KEY").ok(),
        env::var("TRUST_PROXY").is_ok_and(|v| v == "1" || v == "true"),
        env::var("RATE_PER_MINUTE").ok().and_then(|v| v.parse().ok()).unwrap_or(120),
        env::var("MAX_LIVE_PER_CLIENT").ok().and_then(|v| v.parse().ok()).unwrap_or(4),
    );
    if !guard.has_key() {
        tracing::warn!("APP_KEY is not set: anyone can use this backend. Set it before exposing the server.");
    }

    // Everything but /health needs the app key and is rate limited.
    let app = Router::new()
        .route("/trains", get(get_trains))
        .route("/live", get(live))
        .route("/timetable", get(get_timetable))
        .layer(axum::Extension(guard.clone()))
        .layer(axum::middleware::from_fn_with_state(guard, guard::check))
        .route("/health", get(|| async { "ok" }))
        .with_state(state);

    tracing::info!("listening on http://{bind}");
    let listener = tokio::net::TcpListener::bind(bind).await?;
    axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>()).await?;
    Ok(())
}

/// Keep a subscription to the HFP metro feed alive forever, reconnecting on errors.
async fn run_feed(state: AppState, host: String, port: u16) {
    let client_id = format!("metrotutka-{}", std::process::id());
    let mut opts = MqttOptions::new(client_id, host.clone(), port);
    opts.set_keep_alive(Duration::from_secs(30));
    if port == 8883 {
        opts.set_transport(Transport::tls_with_default_config());
    }
    let (client, mut eventloop) = AsyncClient::new(opts, 100);

    loop {
        match eventloop.poll().await {
            Ok(Event::Incoming(Packet::ConnAck(_))) => {
                tracing::info!("connected to {host}:{port}, subscribing to {TOPIC}");
                if let Err(e) = client.subscribe(TOPIC, QoS::AtMostOnce).await {
                    tracing::error!("subscribe failed: {e}");
                }
            }
            Ok(Event::Incoming(Packet::Publish(p))) => {
                if let Some(u) = hfp::parse(&p.topic, &p.payload) {
                    state.apply(u).await;
                }
            }
            Ok(_) => {}
            Err(e) => {
                tracing::warn!("feed error: {e}; reconnecting in 5 s");
                tokio::time::sleep(Duration::from_secs(5)).await;
            }
        }
    }
}

/// The shift number comes from the undocumented `line` field; warn loudly if HSL stops sending it.
async fn watch_shift_field(state: AppState) {
    let mut tick = tokio::time::interval(Duration::from_secs(60));
    loop {
        tick.tick().await;
        let last = *state.last_shift_seen.read().await;
        match last {
            Some(t) if t.elapsed() > Duration::from_secs(600) => {
                tracing::warn!("no shift number (`line` field) seen for {} s — HSL may have changed the feed", t.elapsed().as_secs())
            }
            _ => {}
        }
    }
}

async fn get_trains(State(state): State<AppState>) -> impl IntoResponse {
    Json(state.snapshot().await)
}

/// Today's metro timetable, so the app can list scheduled arrivals.
async fn get_timetable(State(state): State<AppState>) -> impl IntoResponse {
    Json(state.timetable_today().await)
}

async fn live(
    ws: WebSocketUpgrade,
    State(state): State<AppState>,
    axum::Extension(guard): axum::Extension<guard::Guard>,
    axum::Extension(guard::ClientIp(ip)): axum::Extension<guard::ClientIp>,
) -> axum::response::Response {
    // Each address may keep only a few live connections open at once.
    let Some(slot) = guard.open_live(ip) else {
        return axum::http::StatusCode::TOO_MANY_REQUESTS.into_response();
    };
    ws.on_upgrade(move |socket| push_snapshots(socket, state, slot))
}

async fn push_snapshots(mut socket: WebSocket, state: AppState, _slot: guard::LiveSlot) {
    let mut tick = tokio::time::interval(Duration::from_secs(2));
    loop {
        tick.tick().await;
        let json = match serde_json::to_string(&state.snapshot().await) {
            Ok(j) => j,
            Err(_) => continue,
        };
        if socket.send(Message::Text(json.into())).await.is_err() {
            return;
        }
    }
}
