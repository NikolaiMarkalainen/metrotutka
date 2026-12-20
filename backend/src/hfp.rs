//! Parsing of HSL high-frequency positioning (HFP) metro messages.
//! See docs/CONCEPT.md for which fields are trustworthy for the metro.

use serde::Deserialize;

#[derive(Debug, Deserialize)]
pub struct Envelope {
    #[serde(rename = "VP")]
    pub vp: Option<Vp>,
}

#[derive(Debug, Deserialize)]
pub struct Vp {
    pub desi: Option<String>,
    pub dir: Option<String>,
    pub veh: u32,
    pub tst: Option<String>,
    pub lat: Option<f64>,
    pub long: Option<f64>,
    pub spd: Option<f64>,
    pub hdg: Option<i32>,
    pub oday: Option<String>,
    pub start: Option<String>,
    pub stop: Option<serde_json::Value>,
    pub route: Option<String>,
    /// Undocumented for the metro; appears to be a per-day running number.
    /// Present in only ~1 in 5 messages.
    pub line: Option<serde_json::Value>,
}

/// A parsed position update for one metro unit.
#[derive(Debug, Clone)]
pub struct Update {
    pub veh: u32,
    pub route: String,
    pub dir: String,
    pub headsign: String,
    pub start: String,
    pub oday: String,
    pub lat: Option<f64>,
    pub lon: Option<f64>,
    pub speed: Option<f64>,
    pub heading: Option<i32>,
    pub next_stop: Option<String>,
    pub line: Option<u32>,
    pub tst: Option<String>,
}

/// Parse one MQTT message (topic + payload). Returns None for anything
/// that is not a usable metro VP message.
pub fn parse(topic: &str, payload: &[u8]) -> Option<Update> {
    let env: Envelope = serde_json::from_slice(payload).ok()?;
    let vp = env.vp?;
    // /hfp/v2/journey/ongoing/vp/metro/<oper>/<veh>/<route>/<dir>/<headsign>/...
    let headsign = topic.split('/').nth(11).unwrap_or("").to_string();
    let line = vp.line.as_ref().and_then(value_to_u32);
    let next_stop = vp.stop.as_ref().and_then(|v| match v {
        serde_json::Value::Null => None,
        serde_json::Value::String(s) => Some(s.clone()),
        other => Some(other.to_string()),
    });
    Some(Update {
        veh: vp.veh,
        route: vp.desi.or(vp.route).unwrap_or_default(),
        dir: vp.dir.unwrap_or_default(),
        headsign,
        start: vp.start.unwrap_or_default(),
        oday: vp.oday.unwrap_or_default(),
        lat: vp.lat,
        lon: vp.long,
        speed: vp.spd,
        heading: vp.hdg,
        next_stop,
        line,
        tst: vp.tst,
    })
}

fn value_to_u32(v: &serde_json::Value) -> Option<u32> {
    match v {
        serde_json::Value::String(s) => s.trim().parse().ok(),
        serde_json::Value::Number(n) => n.as_u64().map(|n| n as u32),
        _ => None,
    }
}

/// Train model from the unit number: 1xx = M100, 2xx = M200, 3xx = M300.
pub fn model_for(veh: u32) -> &'static str {
    match veh / 100 {
        1 => "M100",
        2 => "M200",
        3 => "M300",
        _ => "unknown",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_sample_message() {
        let topic = "/hfp/v2/journey/ongoing/vp/metro/0050/00217/31M1/1/Vuosaari/16:36/2214601/4/60;24/17/78/42";
        let payload = br#"{"VP":{"desi":"M1","dir":"1","oper":50,"veh":217,"tst":"2026-12-20T14:50:01.456Z","tsi":1797778201,"spd":2.4,"hdg":90,"lat":60.174460739,"long":24.782302006,"acc":null,"dl":null,"odo":null,"drst":null,"oday":"2026-12-20","line":"16","start":"16:36","loc":"MAN","stop":2214601,"route":"31M1","occu":0,"seq":1}}"#;
        let u = parse(topic, payload).unwrap();
        assert_eq!(u.veh, 217);
        assert_eq!(u.route, "M1");
        assert_eq!(u.headsign, "Vuosaari");
        assert_eq!(u.line, Some(16));
        assert_eq!(u.next_stop.as_deref(), Some("2214601"));
        assert_eq!(model_for(u.veh), "M200");
    }

    #[test]
    fn missing_line_is_none() {
        let payload = br#"{"VP":{"desi":"M2","dir":"2","veh":173,"oday":"2026-12-20","start":"16:17","stop":null,"route":"31M2"}}"#;
        let u = parse("/hfp/v2/journey/ongoing/vp/metro/0050/00173/31M2/2/Tapiola/16:17", payload).unwrap();
        assert_eq!(u.line, None);
        assert_eq!(u.next_stop, None);
    }
}
