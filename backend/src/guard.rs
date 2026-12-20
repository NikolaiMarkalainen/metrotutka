//! Request guard: an app key and per-address rate limits.
//!
//! The app key is a shared value built into the app (`--dart-define`) and set on
//! the server (`APP_KEY`). It keeps scanners and casual reuse out; it is not a
//! real secret, since anyone with the APK can extract it. If it leaks, set a new
//! one on the server and give out a new APK. With no `APP_KEY` set (local
//! development) every request is let through and a warning is logged at startup.
//!
//! Rate limits are per client address: requests per minute, and open live
//! connections at once. Behind a reverse proxy (Caddy), set `TRUST_PROXY=1` so
//! the client address is read from `X-Forwarded-For` instead of the proxy's.

use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use axum::{
    extract::{ConnectInfo, Request, State},
    http::{HeaderMap, StatusCode},
    middleware::Next,
    response::{IntoResponse, Response},
};

/// Header the app sends its key in.
pub const KEY_HEADER: &str = "x-app-key";

#[derive(Clone)]
pub struct Guard {
    inner: Arc<Inner>,
}

struct Inner {
    key: Option<String>,
    trust_proxy: bool,
    per_minute: u32,
    max_live: u32,
    clients: Mutex<HashMap<IpAddr, Client>>,
}

struct Client {
    window: Instant,
    requests: u32,
    live: u32,
}

impl Guard {
    pub fn new(key: Option<String>, trust_proxy: bool, per_minute: u32, max_live: u32) -> Self {
        Self {
            inner: Arc::new(Inner {
                key: key.filter(|k| !k.is_empty()),
                trust_proxy,
                per_minute,
                max_live,
                clients: Mutex::new(HashMap::new()),
            }),
        }
    }

    pub fn has_key(&self) -> bool {
        self.inner.key.is_some()
    }

    fn key_ok(&self, headers: &HeaderMap) -> bool {
        let Some(want) = &self.inner.key else { return true };
        let got = headers.get(KEY_HEADER).map(|v| v.as_bytes()).unwrap_or_default();
        constant_time_eq(got, want.as_bytes())
    }

    fn client_ip(&self, headers: &HeaderMap, peer: IpAddr) -> IpAddr {
        if self.inner.trust_proxy
            && let Some(ip) = headers
                .get("x-forwarded-for")
                .and_then(|v| v.to_str().ok())
                .and_then(|v| v.split(',').next())
                .and_then(|v| v.trim().parse().ok())
        {
            return ip;
        }
        peer
    }

    /// Count a request; false when the address is over its limit this minute.
    fn allow(&self, ip: IpAddr) -> bool {
        let mut clients = self.inner.clients.lock().unwrap();
        let now = Instant::now();
        // Forget idle addresses so the table cannot grow without bound.
        if clients.len() > 10_000 {
            clients.retain(|_, c| c.live > 0 || now.duration_since(c.window) < Duration::from_secs(60));
        }
        let c = clients.entry(ip).or_insert(Client { window: now, requests: 0, live: 0 });
        if now.duration_since(c.window) >= Duration::from_secs(60) {
            c.window = now;
            c.requests = 0;
        }
        c.requests += 1;
        c.requests <= self.inner.per_minute
    }

    /// Reserve a live connection for the address; None when it already has the maximum.
    pub fn open_live(&self, ip: IpAddr) -> Option<LiveSlot> {
        let mut clients = self.inner.clients.lock().unwrap();
        let c = clients.entry(ip).or_insert(Client { window: Instant::now(), requests: 0, live: 0 });
        if c.live >= self.inner.max_live {
            return None;
        }
        c.live += 1;
        Some(LiveSlot { guard: self.clone(), ip })
    }
}

/// An open live connection; frees its slot when dropped.
pub struct LiveSlot {
    guard: Guard,
    ip: IpAddr,
}

impl Drop for LiveSlot {
    fn drop(&mut self) {
        if let Some(c) = self.guard.inner.clients.lock().unwrap().get_mut(&self.ip) {
            c.live = c.live.saturating_sub(1);
        }
    }
}

/// The client address of a request, as the guard sees it.
#[derive(Clone, Copy)]
pub struct ClientIp(pub IpAddr);

/// Middleware: check the app key and the request rate, and record the client address.
pub async fn check(State(guard): State<Guard>, mut req: Request, next: Next) -> Response {
    if !guard.key_ok(req.headers()) {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    let peer = req
        .extensions()
        .get::<ConnectInfo<SocketAddr>>()
        .map(|c| c.0.ip())
        .unwrap_or(IpAddr::from([0, 0, 0, 0]));
    let ip = guard.client_ip(req.headers(), peer);
    if !guard.allow(ip) {
        return StatusCode::TOO_MANY_REQUESTS.into_response();
    }
    req.extensions_mut().insert(ClientIp(ip));
    next.run(req).await
}

fn constant_time_eq(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    a.iter().zip(b).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

#[cfg(test)]
mod tests {
    use super::*;
    use axum::{body::Body, http::Request as HttpRequest, routing::get, Router};
    use tower::ServiceExt;

    fn app(guard: Guard) -> Router {
        Router::new()
            .route("/trains", get(|| async { "trains" }))
            .layer(axum::middleware::from_fn_with_state(guard, check))
            .route("/health", get(|| async { "ok" }))
            .layer(axum::extract::connect_info::MockConnectInfo(SocketAddr::from(([10, 0, 0, 1], 5000))))
    }

    async fn status(app: &Router, path: &str, key: Option<&str>, fwd: Option<&str>) -> StatusCode {
        let mut req = HttpRequest::get(path);
        if let Some(k) = key {
            req = req.header(KEY_HEADER, k);
        }
        if let Some(f) = fwd {
            req = req.header("x-forwarded-for", f);
        }
        app.clone().oneshot(req.body(Body::empty()).unwrap()).await.unwrap().status()
    }

    #[tokio::test]
    async fn requires_the_app_key_except_for_health() {
        let app = app(Guard::new(Some("s3cret".into()), false, 100, 3));
        assert_eq!(status(&app, "/trains", None, None).await, StatusCode::UNAUTHORIZED);
        assert_eq!(status(&app, "/trains", Some("wrong"), None).await, StatusCode::UNAUTHORIZED);
        assert_eq!(status(&app, "/trains", Some("s3cret"), None).await, StatusCode::OK);
        assert_eq!(status(&app, "/health", None, None).await, StatusCode::OK);
    }

    #[tokio::test]
    async fn no_key_configured_lets_everything_through() {
        let app = app(Guard::new(None, false, 100, 3));
        assert_eq!(status(&app, "/trains", None, None).await, StatusCode::OK);
    }

    #[tokio::test]
    async fn limits_requests_per_address() {
        let app = app(Guard::new(None, true, 3, 3));
        for _ in 0..3 {
            assert_eq!(status(&app, "/trains", None, Some("1.2.3.4")).await, StatusCode::OK);
        }
        assert_eq!(status(&app, "/trains", None, Some("1.2.3.4")).await, StatusCode::TOO_MANY_REQUESTS);
        // Another client behind the same proxy is counted on its own.
        assert_eq!(status(&app, "/trains", None, Some("5.6.7.8")).await, StatusCode::OK);
    }

    #[test]
    fn limits_live_connections_per_address() {
        let g = Guard::new(None, false, 100, 2);
        let ip = IpAddr::from([1, 2, 3, 4]);
        let a = g.open_live(ip).unwrap();
        let _b = g.open_live(ip).unwrap();
        assert!(g.open_live(ip).is_none());
        drop(a);
        assert!(g.open_live(ip).is_some());
    }
}
