//! HSL disruption notices for the metro, from HSL's public GTFS-Realtime service
//! alerts feed (no API key). Only the Finnish text is kept: the app is Finnish only.
//!
//! The protobuf messages are declared here by hand with just the fields we use
//! (field numbers from gtfs-realtime.proto); prost skips everything else.

use std::time::Duration;

use prost::Message;
use serde::Serialize;

use crate::state::AppState;

pub const DEFAULT_URL: &str = "https://realtime.hsl.fi/realtime/service-alerts/v2/hsl";

/// A metro disruption notice, ready for the app.
#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct Alert {
    pub id: String,
    pub header: String,
    pub description: String,
    pub url: Option<String>,
}

#[derive(Clone, PartialEq, Message)]
struct FeedMessage {
    #[prost(message, repeated, tag = "2")]
    entity: Vec<FeedEntity>,
}

#[derive(Clone, PartialEq, Message)]
struct FeedEntity {
    #[prost(string, optional, tag = "1")]
    id: Option<String>,
    #[prost(message, optional, tag = "5")]
    alert: Option<GtfsAlert>,
}

#[derive(Clone, PartialEq, Message)]
struct GtfsAlert {
    #[prost(message, repeated, tag = "1")]
    active_period: Vec<TimeRange>,
    #[prost(message, repeated, tag = "5")]
    informed_entity: Vec<EntitySelector>,
    #[prost(message, optional, tag = "8")]
    url: Option<TranslatedString>,
    #[prost(message, optional, tag = "10")]
    header_text: Option<TranslatedString>,
    #[prost(message, optional, tag = "11")]
    description_text: Option<TranslatedString>,
}

#[derive(Clone, PartialEq, Message)]
struct TimeRange {
    #[prost(uint64, optional, tag = "1")]
    start: Option<u64>,
    #[prost(uint64, optional, tag = "2")]
    end: Option<u64>,
}

#[derive(Clone, PartialEq, Message)]
struct EntitySelector {
    #[prost(string, optional, tag = "2")]
    route_id: Option<String>,
    #[prost(int32, optional, tag = "3")]
    route_type: Option<i32>,
}

#[derive(Clone, PartialEq, Message)]
struct TranslatedString {
    #[prost(message, repeated, tag = "1")]
    translation: Vec<Translation>,
}

#[derive(Clone, PartialEq, Message)]
struct Translation {
    #[prost(string, optional, tag = "1")]
    text: Option<String>,
    #[prost(string, optional, tag = "2")]
    language: Option<String>,
}

impl TranslatedString {
    /// The Finnish text; falls back to a translation without a language tag.
    fn finnish(&self) -> Option<String> {
        let pick = |want: Option<&str>| {
            self.translation.iter().find(|t| t.language.as_deref() == want).and_then(|t| t.text.clone())
        };
        pick(Some("fi")).or_else(|| pick(None)).filter(|s| !s.trim().is_empty())
    }
}

/// Metro alerts active at `now` (Unix seconds) from a raw feed.
pub fn metro_alerts(bytes: &[u8], now: u64) -> anyhow::Result<Vec<Alert>> {
    let feed = FeedMessage::decode(bytes)?;
    Ok(feed
        .entity
        .into_iter()
        .filter_map(|e| {
            let a = e.alert?;
            let metro = a
                .informed_entity
                .iter()
                .any(|s| s.route_id.as_deref().is_some_and(|r| r.starts_with("31M")) || s.route_type == Some(1));
            let active = a.active_period.is_empty()
                || a.active_period.iter().any(|p| p.start.unwrap_or(0) <= now && p.end.is_none_or(|end| end == 0 || now < end));
            if !metro || !active {
                return None;
            }
            Some(Alert {
                id: e.id.unwrap_or_default(),
                header: a.header_text.as_ref().and_then(TranslatedString::finnish)?,
                description: a.description_text.as_ref().and_then(TranslatedString::finnish).unwrap_or_default(),
                url: a.url.as_ref().and_then(TranslatedString::finnish),
            })
        })
        .collect())
}

/// Poll the alerts feed every minute and keep the metro alerts in the state.
pub async fn run(state: AppState, url: String) {
    let client = reqwest::Client::builder().timeout(Duration::from_secs(20)).build().expect("http client");
    let mut tick = tokio::time::interval(Duration::from_secs(60));
    loop {
        tick.tick().await;
        let result = async {
            let bytes = client.get(&url).send().await?.error_for_status()?.bytes().await?;
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH)?.as_secs();
            metro_alerts(&bytes, now)
        }
        .await;
        match result {
            Ok(alerts) => {
                tracing::debug!("{} metro alert(s)", alerts.len());
                state.set_alerts(alerts).await;
            }
            // Keep the last known alerts if HSL is briefly unreachable.
            Err(e) => tracing::warn!("service alerts fetch failed: {e}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ts(fi: &str) -> TranslatedString {
        TranslatedString {
            translation: vec![
                Translation { text: Some(format!("{fi} (en)")), language: Some("en".into()) },
                Translation { text: Some(fi.into()), language: Some("fi".into()) },
            ],
        }
    }

    #[test]
    fn keeps_active_metro_alerts_in_finnish() {
        let alert = |id: &str, route: &str, end: u64| FeedEntity {
            id: Some(id.into()),
            alert: Some(GtfsAlert {
                active_period: vec![TimeRange { start: Some(100), end: Some(end) }],
                informed_entity: vec![EntitySelector { route_id: Some(route.into()), route_type: None }],
                url: Some(ts("https://www.hsl.fi/x")),
                header_text: Some(ts("Metroliikenteessä häiriö")),
                description_text: Some(ts("Junat kulkevat harvemmin.")),
            }),
        };
        let feed = FeedMessage {
            entity: vec![alert("a", "31M1", 1000), alert("bus", "1001", 1000), alert("old", "31M2", 150)],
        };
        let got = metro_alerts(&feed.encode_to_vec(), 500).unwrap();
        assert_eq!(got.len(), 1);
        assert_eq!(got[0].id, "a");
        assert_eq!(got[0].header, "Metroliikenteessä häiriö");
        assert_eq!(got[0].description, "Junat kulkevat harvemmin.");
        assert_eq!(got[0].url.as_deref(), Some("https://www.hsl.fi/x"));
    }
}
