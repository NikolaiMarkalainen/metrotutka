//! The latest app release on GitHub, so the app can tell users about updates
//! without each phone contacting GitHub itself.

use std::time::Duration;

use serde::{Deserialize, Serialize};

use crate::state::AppState;

pub const DEFAULT_URL: &str = "https://api.github.com/repos/NikolaiMarkalainen/metrotutka/releases/latest";

/// The newest published APK.
#[derive(Serialize, Clone, Debug, PartialEq)]
pub struct AppRelease {
    pub version: String,
    pub build: u32,
    /// Direct download link to the APK, or the release page if it has none.
    pub url: String,
}

#[derive(Deserialize)]
struct GhRelease {
    tag_name: String,
    html_url: String,
    #[serde(default)]
    assets: Vec<GhAsset>,
}

#[derive(Deserialize)]
struct GhAsset {
    name: String,
    browser_download_url: String,
}

/// Parse GitHub's "latest release" answer. App releases are tagged
/// `app-<version>-<build>`; anything else is ignored.
pub fn parse(json: &[u8]) -> Option<AppRelease> {
    let r: GhRelease = serde_json::from_slice(json).ok()?;
    let (version, build) = r.tag_name.strip_prefix("app-")?.rsplit_once('-')?;
    let url = r
        .assets
        .iter()
        .find(|a| a.name.ends_with(".apk"))
        .map_or(r.html_url, |a| a.browser_download_url.clone());
    Some(AppRelease { version: version.to_string(), build: build.parse().ok()?, url })
}

/// Check GitHub every 5 minutes (12 calls an hour, well inside its limit of 60
/// unauthenticated calls an hour), so phones hear of a new release soon after it is published.
pub async fn run(state: AppState, url: String) {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(20))
        .user_agent("metrotutka-backend")
        .build()
        .expect("http client");
    let mut tick = tokio::time::interval(Duration::from_secs(5 * 60));
    loop {
        tick.tick().await;
        let result = async {
            let bytes = client
                .get(&url)
                .header("Accept", "application/vnd.github+json")
                .send()
                .await?
                .error_for_status()?
                .bytes()
                .await?;
            anyhow::Ok(parse(&bytes))
        }
        .await;
        match result {
            Ok(Some(release)) => state.set_app_release(release).await,
            Ok(None) => tracing::warn!("latest release is not an app release"),
            // Keep the last known release if GitHub is briefly unreachable.
            Err(e) => tracing::warn!("app release check failed: {e}"),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_app_release() {
        let json = br#"{"tag_name":"app-1.0.0-31","html_url":"https://github.com/x/y/releases/tag/app-1.0.0-31",
            "assets":[{"name":"metrotutka-1.0.0-31.apk","browser_download_url":"https://github.com/x/y/releases/download/app-1.0.0-31/metrotutka-1.0.0-31.apk"}]}"#;
        assert_eq!(
            parse(json),
            Some(AppRelease {
                version: "1.0.0".into(),
                build: 31,
                url: "https://github.com/x/y/releases/download/app-1.0.0-31/metrotutka-1.0.0-31.apk".into()
            })
        );
    }

    #[test]
    fn ignores_other_releases() {
        assert_eq!(parse(br#"{"tag_name":"backend","html_url":"u","assets":[]}"#), None);
        assert_eq!(parse(b"not json"), None);
    }
}
