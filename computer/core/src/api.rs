//! Talking to the ReThink server, as a linked device of platform "computer". The server marks a device as seen whenever
//! it calls, and the parent reads that as "Checked …", so the computer only calls after it has reached the iPhone.

use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::json;

pub const SERVER: &str = "https://rethink-family.pages.dev";

#[derive(Debug, thiserror::Error)]
pub enum ApiError {
    /// The parent removed this computer from ReThink (or its key is no longer valid).
    #[error("this computer is no longer linked")]
    Unlinked,
    #[error("{0}")]
    Refused(String),
    #[error("couldn't reach ReThink: {0}")]
    Offline(String),
}

pub type Result<T> = std::result::Result<T, ApiError>;

#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "camelCase", default)]
pub struct Keyboard {
    pub alerts: bool,
    pub wellbeing: bool,
    pub incoming: bool,
    pub photos: bool,
}

#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq)]
#[serde(default)]
pub struct Policy {
    pub keyboard: Keyboard,
}

impl Policy {
    /// The server's defaults, until it sends the family's own.
    pub fn defaults() -> Policy {
        Policy { keyboard: Keyboard { alerts: true, wellbeing: true, incoming: true, photos: true } }
    }
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Claimed {
    pub claim_id: String,
    pub claim_token: String,
    #[serde(default)]
    pub child: Named,
}

#[derive(Clone, Debug, Default, Deserialize)]
pub struct Named {
    #[serde(default)]
    pub name: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum ClaimStatus {
    Waiting,
    Approved { device_token: String, child_name: String },
    /// Declined or expired: ask for a new code.
    Ended(String),
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CheckinReply {
    #[serde(default)]
    pub child: Named,
    #[serde(default)]
    pub policy_version: Option<i64>,
    #[serde(default)]
    pub policy: Option<Policy>,
}

/// One alert, as the phones send them.
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Alert {
    pub client_id: String,
    /// "sent", "incoming" or "photo".
    pub kind: String,
    pub level: String,
    pub score: f64,
    pub reason: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub category: Option<String>,
    pub message: String,
    pub app_name: String,
    pub app_package: String,
    pub recipient: String,
    /// Milliseconds, as the server keeps time.
    pub occurred_at: i64,
}

pub struct Api {
    base: String,
    http: reqwest::Client,
}

/// The real server, or RETHINK_SERVER for testing against one on this computer.
pub fn server() -> String {
    let base = std::env::var("RETHINK_SERVER").ok().filter(|s| s.starts_with("https://") || s.starts_with("http://127.0.0.1:") || s.starts_with("http://localhost:"));
    base.as_deref().unwrap_or(SERVER).trim_end_matches('/').to_string()
}

impl Api {
    /// The real server, or RETHINK_SERVER for testing against one on this computer.
    pub fn new() -> Api {
        Api::at(&server())
    }

    pub fn at(base: &str) -> Api {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(30))
            .user_agent(concat!("ReThink-Computer/", env!("CARGO_PKG_VERSION")))
            .build()
            .expect("an HTTP client");
        Api { base: base.trim_end_matches('/').to_string(), http }
    }

    async fn call(&self, method: reqwest::Method, path: &str, token: Option<&str>, body: Option<serde_json::Value>) -> Result<serde_json::Value> {
        let mut req = self.http.request(method, format!("{}{}", self.base, path));
        if let Some(t) = token {
            req = req.bearer_auth(t);
        }
        if let Some(b) = body {
            req = req.json(&b);
        }
        let res = req.send().await.map_err(|e| ApiError::Offline(e.without_url().to_string()))?;
        let status = res.status();
        let value: serde_json::Value = res.json().await.unwrap_or(serde_json::Value::Null);
        if status.as_u16() == 401 && token.is_some() {
            return Err(ApiError::Unlinked);
        }
        if !status.is_success() {
            let msg = value.get("error").and_then(|e| e.as_str()).unwrap_or("Something went wrong.").to_string();
            return Err(ApiError::Refused(msg));
        }
        Ok(value)
    }

    /// Claims the parent's 6-digit code. The parent then approves this computer.
    pub async fn claim(&self, code: &str, device_name: &str, model: &str, os_version: &str) -> Result<Claimed> {
        let body = json!({ "code": code, "platform": "computer", "deviceName": device_name, "model": model, "osVersion": os_version });
        let v = self.call(reqwest::Method::POST, "/v1/link/claim", None, Some(body)).await?;
        serde_json::from_value(v).map_err(|e| ApiError::Refused(e.to_string()))
    }

    pub async fn claim_status(&self, claim: &Claimed) -> Result<ClaimStatus> {
        let v = self.call(reqwest::Method::GET, &format!("/v1/link/claim/{}", claim.claim_id), Some(&claim.claim_token), None).await;
        let v = match v {
            Err(ApiError::Unlinked) => return Ok(ClaimStatus::Ended("expired".into())),
            other => other?,
        };
        Ok(parse_status(&v))
    }

    /// Says this computer has just checked the iPhone, and gets the family's rules when they've changed.
    pub async fn checkin(&self, token: &str, policy_version: Option<i64>, status: serde_json::Value) -> Result<CheckinReply> {
        let body = json!({
            "status": status,
            "policyVersion": policy_version,
            "appVersion": env!("CARGO_PKG_VERSION"),
            "timezone": local_timezone(),
        });
        let v = self.call(reqwest::Method::POST, "/v1/device/checkin", Some(token), Some(body)).await?;
        serde_json::from_value(v).map_err(|e| ApiError::Refused(e.to_string()))
    }

    pub async fn alert(&self, token: &str, alert: &Alert) -> Result<()> {
        let body = serde_json::to_value(alert).map_err(|e| ApiError::Refused(e.to_string()))?;
        self.call(reqwest::Method::POST, "/v1/device/alerts", Some(token), Some(body)).await.map(|_| ())
    }

    /// Removes this computer from the family (when the parent chooses to, on this computer).
    pub async fn unlink(&self, token: &str) -> Result<()> {
        match self.call(reqwest::Method::POST, "/v1/device/unlink", Some(token), Some(json!({}))).await {
            Ok(_) | Err(ApiError::Unlinked) => Ok(()),
            Err(e) => Err(e),
        }
    }
}

impl Default for Api {
    fn default() -> Self {
        Api::new()
    }
}

pub fn parse_status(v: &serde_json::Value) -> ClaimStatus {
    match v.get("status").and_then(|s| s.as_str()).unwrap_or("") {
        "waiting" | "claimed" => ClaimStatus::Waiting,
        "approved" => match v.get("deviceToken").and_then(|t| t.as_str()) {
            Some(t) => ClaimStatus::Approved {
                device_token: t.to_string(),
                child_name: v.pointer("/child/name").and_then(|n| n.as_str()).unwrap_or("your child").to_string(),
            },
            None => ClaimStatus::Ended("used".into()),
        },
        other => ClaimStatus::Ended(other.to_string()),
    }
}

/// The IANA name of this computer's time zone, if it can be found (routines and the weekly email use it).
fn local_timezone() -> Option<String> {
    if let Ok(tz) = std::env::var("TZ") {
        if tz.contains('/') {
            return Some(tz.trim_start_matches(':').to_string());
        }
    }
    #[cfg(unix)]
    {
        if let Ok(link) = std::fs::read_link("/etc/localtime") {
            let s = link.to_string_lossy().to_string();
            if let Some(i) = s.find("zoneinfo/") {
                return Some(s[i + 9..].to_string());
            }
        }
        if let Ok(s) = std::fs::read_to_string("/etc/timezone") {
            let s = s.trim();
            if s.contains('/') {
                return Some(s.to_string());
            }
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_claim_status() {
        assert_eq!(parse_status(&json!({ "status": "waiting" })), ClaimStatus::Waiting);
        assert_eq!(
            parse_status(&json!({ "status": "approved", "deviceToken": "d_x", "child": { "name": "Alex" } })),
            ClaimStatus::Approved { device_token: "d_x".into(), child_name: "Alex".into() }
        );
        assert_eq!(parse_status(&json!({ "status": "declined" })), ClaimStatus::Ended("declined".into()));
    }

    #[test]
    fn alert_is_what_the_server_reads() {
        let a = Alert {
            client_id: "im-1".into(),
            kind: "sent".into(),
            level: "alert".into(),
            score: 0.9,
            reason: "kys".into(),
            category: None,
            message: "kys loser".into(),
            app_name: "Messages".into(),
            app_package: "com.apple.MobileSMS".into(),
            recipient: "Jordan".into(),
            occurred_at: 1,
        };
        let v = serde_json::to_value(a).unwrap();
        for k in ["clientId", "kind", "level", "score", "reason", "message", "appName", "appPackage", "recipient", "occurredAt"] {
            assert!(v.get(k).is_some(), "{k}");
        }
        assert!(v.get("category").is_none());
    }

    #[test]
    fn policy_reads_the_servers() {
        let p: Policy = serde_json::from_value(json!({ "keyboard": { "alerts": true, "incoming": true, "photos": false, "warn": true } })).unwrap();
        assert!(p.keyboard.incoming && p.keyboard.alerts && !p.keyboard.photos && !p.keyboard.wellbeing);
    }
}
