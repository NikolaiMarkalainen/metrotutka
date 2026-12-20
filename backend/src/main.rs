//! Metrotutka backend: subscribes to HSL's public HFP metro feed and serves
//! a live snapshot of trains (model, units, shift, location) to the app.
//! The HSL feed needs no API key; nothing secret is configured here.

mod hfp;
mod state;

use std::{env, net::SocketAddr, path::PathBuf, time::Duration};

use axum::{
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        State,
    },
    http::StatusCode,
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use rumqttc::{AsyncClient, Event, MqttOptions, Packet, QoS, Transport};
use state::{AppState, Mapping};

const TOPIC: &str = "/hfp/v2/journey/ongoing/vp/metro/#";

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(tracing_subscriber::EnvFilter::try_from_default_env().unwrap_or_else(|_| "info".into()))
        .init();

    let bind: SocketAddr = env::var("BIND_ADDR").unwrap_or_else(|_| "0.0.0.0:8080".into()).parse()?;
    let mappings_path = PathBuf::from(env::var("MAPPINGS_PATH").unwrap_or_else(|_| "data/shift_mappings.json".into()));
    let mqtt_host = env::var("HFP_HOST").unwrap_or_else(|_| "mqtt.hsl.fi".into());
    let mqtt_port: u16 = env::var("HFP_PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(8883);

    let state = AppState::load(mappings_path).await;
    tokio::spawn(run_feed(state.clone(), mqtt_host, mqtt_port));
    tokio::spawn(watch_line_field(state.clone()));

    let app = Router::new()
        .route("/health", get(|| async { "ok" }))
        .route("/trains", get(get_trains))
        .route("/live", get(live))
        .route("/mappings", get(get_mappings).post(post_mapping))
        .with_state(state);

    tracing::info!("listening on http://{bind}");
    let listener = tokio::net::TcpListener::bind(bind).await?;
    axum::serve(listener, app).await?;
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

/// The `line` field is undocumented; warn loudly if HSL stops sending it.
async fn watch_line_field(state: AppState) {
    let mut tick = tokio::time::interval(Duration::from_secs(60));
    loop {
        tick.tick().await;
        let last = *state.last_line_seen.read().await;
        match last {
            Some(t) if t.elapsed() > Duration::from_secs(600) => {
                tracing::warn!("no `line` field seen for {} s — HSL may have changed the feed", t.elapsed().as_secs())
            }
            _ => {}
        }
    }
}

async fn get_trains(State(state): State<AppState>) -> impl IntoResponse {
    Json(state.snapshot().await)
}

async fn live(ws: WebSocketUpgrade, State(state): State<AppState>) -> impl IntoResponse {
    ws.on_upgrade(move |socket| push_snapshots(socket, state))
}

async fn push_snapshots(mut socket: WebSocket, state: AppState) {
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

async fn get_mappings(State(state): State<AppState>) -> impl IntoResponse {
    Json(state.mappings().await)
}

async fn post_mapping(State(state): State<AppState>, Json(m): Json<Mapping>) -> impl IntoResponse {
    match state.set_mapping(m).await {
        Ok(()) => (StatusCode::NO_CONTENT, String::new()),
        Err(e) => (StatusCode::BAD_REQUEST, e.to_string()),
    }
}
