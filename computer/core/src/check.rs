//! A check, start to finish: reach the iPhone, update its encrypted backup, tell ReThink the computer has checked,
//! read the new messages and pictures, and send the alerts. Also linking: the parent's code, then the iPhone.

use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::json;

use crate::api::{Alert, Api, ApiError, ClaimStatus, Claimed, Named, Policy};
use crate::backup::{Backup, BackupError};
use crate::classifier::{Classifier, Level};
use crate::iphone::{self, Paired, PhoneError, Session};
use crate::messages::{self, Contacts, Message};
use crate::photos::PhotoCheck;
use crate::store::{self, Iphone, Store, StoreError};
use crate::topics;

const DAY: i64 = 24 * 3600;
/// The first check looks back this far, so the parent isn't sent years of history.
const FIRST_LOOK: i64 = 7 * DAY;
/// Each check reads a little before where the last one stopped, in case a message arrived late.
const OVERLAP: i64 = 3600;
const MAX_PICTURES: usize = 300;

#[derive(Debug, thiserror::Error)]
pub enum CheckError {
    #[error("this computer isn't linked to ReThink yet")]
    NotLinked,
    #[error("no iPhone has been set up yet")]
    NoIphone,
    #[error(transparent)]
    Phone(#[from] PhoneError),
    #[error(transparent)]
    Backup(#[from] BackupError),
    #[error(transparent)]
    Api(#[from] ApiError),
    #[error(transparent)]
    Store(#[from] StoreError),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Stage {
    Finding,
    BackingUp(f64),
    Reading,
    Sending,
}

#[derive(Clone, Debug, Default)]
pub struct Report {
    pub messages: usize,
    pub pictures: usize,
    pub alerts: usize,
    pub over_wifi: bool,
}

pub fn now() -> i64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs() as i64).unwrap_or(0)
}

fn clip(s: &str, n: usize) -> String {
    s.chars().take(n).collect()
}

/// The files read out of a backup, removed when the check ends however it ends.
struct Work(PathBuf);

impl Drop for Work {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

pub struct Checker {
    pub store: Store,
    pub api: Api,
    classifier: Classifier,
    photos: Option<PhotoCheck>,
}

impl Checker {
    /// [photo_model]: the app's photo_check.onnx; without it, pictures aren't checked.
    pub fn new(store: Store, api: Api, photo_model: Option<&Path>) -> Checker {
        let photos = photo_model.filter(|p| p.exists()).and_then(|p| PhotoCheck::load(p).map_err(|e| log::warn!("photo model: {e}")).ok());
        Checker { store, api, classifier: Classifier::built_in(), photos }
    }

    pub fn photos_available(&self) -> bool {
        self.photos.is_some()
    }

    // ---- linking ------------------------------------------------------------------------------------------------

    /// Claims the parent's 6-digit code; the parent then approves this computer. Returns the child's name.
    pub async fn claim(&self, code: &str) -> Result<String, CheckError> {
        let (name, model, os) = this_computer();
        let c = self.api.claim(code, &name, &model, &os).await?;
        let mut secrets = self.store.secrets()?;
        secrets.claim_token = Some(c.claim_token.clone());
        self.store.save_secrets(&secrets)?;
        let mut st = self.store.state();
        st.claim_id = Some(c.claim_id.clone());
        st.child_name = c.child.name.clone();
        self.store.save_state(&st)?;
        Ok(c.child.name.unwrap_or_else(|| "your child".into()))
    }

    /// Whether the parent has approved the claim yet; once they have, this computer is linked.
    pub async fn claim_status(&self) -> Result<ClaimStatus, CheckError> {
        let mut st = self.store.state();
        let mut secrets = self.store.secrets()?;
        let (Some(id), Some(token)) = (st.claim_id.clone(), secrets.claim_token.clone()) else {
            return Ok(ClaimStatus::Ended("none".into()));
        };
        let status = self.api.claim_status(&Claimed { claim_id: id, claim_token: token, child: Named::default() }).await?;
        match &status {
            ClaimStatus::Approved { device_token, child_name } => {
                secrets.device_token = Some(device_token.clone());
                secrets.claim_token = None;
                self.store.save_secrets(&secrets)?;
                st.claim_id = None;
                st.child_name = Some(child_name.clone());
                self.store.save_state(&st)?;
            }
            ClaimStatus::Ended(_) => {
                secrets.claim_token = None;
                self.store.save_secrets(&secrets)?;
                st.claim_id = None;
                self.store.save_state(&st)?;
            }
            ClaimStatus::Waiting => {}
        }
        Ok(status)
    }

    /// Trusts the iPhone connected by cable (it asks "Trust This Computer?" and for its passcode).
    pub async fn pair(&self, waiting: impl Fn(&str)) -> Result<Iphone, CheckError> {
        let p = iphone::pair_by_cable(waiting).await?;
        let mut secrets = self.store.secrets()?;
        secrets.pairing = Some(p.record.clone());
        let phone = Iphone { udid: p.udid.clone(), name: p.name.clone(), ios: p.ios.clone() };
        let mut st = self.store.state();
        if st.iphone.as_ref().map(|i| &i.udid) != Some(&p.udid) {
            // A different iPhone: its backups have their own password, and reading starts afresh.
            secrets.backup_password = None;
            st.cursors.clear();
        }
        self.store.save_secrets(&secrets)?;
        st.iphone = Some(phone.clone());
        self.store.save_state(&st)?;
        Ok(phone)
    }

    /// Makes sure the iPhone's backups are encrypted with a password this computer has. If they already have a
    /// password, [existing] is it (the parent types it); without it, this asks for it with HasBackupPassword.
    pub async fn prepare_backups(&self, existing: Option<String>) -> Result<(), CheckError> {
        let (paired, mut secrets) = self.paired()?;
        let mut session = Session::open(&paired).await?;
        if session.backups_encrypted().await? {
            match existing.filter(|p| !p.is_empty()) {
                Some(p) => secrets.backup_password = Some(p),
                None if secrets.backup_password.is_some() => return Ok(()),
                None => return Err(PhoneError::HasBackupPassword.into()),
            }
        } else {
            let password = store::new_backup_password();
            std::fs::create_dir_all(self.store.backups()).map_err(StoreError::from)?;
            session.set_backup_password(&self.store.backups(), &password).await?;
            secrets.backup_password = Some(password);
        }
        self.store.save_secrets(&secrets)?;
        Ok(())
    }

    /// Unlinks this computer from ReThink and forgets the iPhone, its backups and the key.
    pub async fn unlink(&self) -> Result<(), CheckError> {
        if let Some(token) = self.store.secrets()?.device_token {
            self.api.unlink(&token).await?;
        }
        self.store.erase()?;
        Ok(())
    }

    fn paired(&self) -> Result<(Paired, store::Secrets), CheckError> {
        let secrets = self.store.secrets()?;
        let phone = self.store.state().iphone.ok_or(CheckError::NoIphone)?;
        let record = secrets.pairing.clone().ok_or(CheckError::NoIphone)?;
        Ok((Paired { udid: phone.udid, name: phone.name, ios: phone.ios, record }, secrets))
    }

    // ---- checking -----------------------------------------------------------------------------------------------

    pub async fn check(&self, stage: Arc<dyn Fn(Stage) + Send + Sync>) -> Result<Report, CheckError> {
        let started = now();
        let mut st = self.store.state();
        st.last_attempt = Some(started);
        self.store.save_state(&st)?;
        let result = self.check_inner(stage).await;
        let mut st = self.store.state();
        match &result {
            Ok(_) => {
                st.last_check = Some(started);
                st.last_error = None;
            }
            Err(e) => st.last_error = Some(e.to_string()),
        }
        self.store.save_state(&st)?;
        result
    }

    async fn check_inner(&self, stage: Arc<dyn Fn(Stage) + Send + Sync>) -> Result<Report, CheckError> {
        let token = self.store.secrets()?.device_token.ok_or(CheckError::NotLinked)?;
        let (paired, secrets) = self.paired()?;
        stage(Stage::Finding);
        let mut session = Session::open(&paired).await?;
        let over_wifi = session.over_wifi;
        let name = session.name().await.unwrap_or(paired.name.clone());
        let ios = session.ios_version().await.unwrap_or(paired.ios.clone());
        let progress = {
            let stage = stage.clone();
            Arc::new(move |p: f64| stage(Stage::BackingUp(p))) as Arc<dyn Fn(f64) + Send + Sync>
        };
        stage(Stage::BackingUp(0.0));
        let dir = session.backup(&self.store.backups(), progress).await?;
        drop(session);

        // Reached the iPhone: now ReThink may say "Checked just now", and sends the family's rules if they changed.
        stage(Stage::Reading);
        let mut st = self.store.state();
        let status = json!({
            "iphone": { "name": name, "iosVersion": ios },
            "overWifi": over_wifi,
            "photoChecks": self.photos.is_some(),
        });
        let reply = self.api.checkin(&token, st.policy_version, status).await?;
        if let Some(p) = reply.policy {
            st.policy = Some(p);
            st.policy_version = reply.policy_version;
        }
        if let Some(n) = reply.child.name {
            st.child_name = Some(n);
        }
        if let Some(phone) = st.iphone.as_mut() {
            phone.name = name;
            phone.ios = ios;
        }
        let policy = st.policy.clone().unwrap_or_else(Policy::defaults);

        let work = Work(self.store.work());
        std::fs::create_dir_all(&work.0).map_err(StoreError::from)?;
        let backup = Backup::open(&dir, secrets.backup_password.as_deref(), &work.0)?;
        let contacts = Contacts::read(&backup, &work.0);
        let mut report = Report { over_wifi, ..Default::default() };
        let mut alerts: Vec<Alert> = std::mem::take(&mut st.pending);
        let first = now() - FIRST_LOOK;
        for app in ["im", "wa"] {
            // After a long time off, no more than 60 days back.
            let since = st.cursors.get(app).map(|c| c - OVERLAP).unwrap_or(first).max(now() - 60 * DAY);
            let list = match app {
                "im" => messages::imessages(&backup, &work.0, &contacts, since)?,
                _ => messages::whatsapp(&backup, &work.0, &contacts, since)?,
            };
            report.messages += list.len();
            for m in &list {
                alerts.extend(self.judge(m, &policy));
                if policy.keyboard.photos && report.pictures < MAX_PICTURES {
                    alerts.extend(self.pictures(&backup, m, &mut report.pictures));
                }
            }
            if let Some(last) = list.iter().map(|m| m.at).max() {
                st.cursors.insert(app.to_string(), last.max(st.cursors.get(app).copied().unwrap_or(0)));
            }
        }
        drop(backup);
        drop(work);

        stage(Stage::Sending);
        let cutoff = now() - 4 * DAY;
        st.reported.retain(|_, at| *at > cutoff);
        for a in alerts {
            if st.reported.contains_key(&a.client_id) {
                continue;
            }
            match self.api.alert(&token, &a).await {
                Ok(()) => {
                    st.reported.insert(a.client_id.clone(), now());
                    report.alerts += 1;
                }
                Err(ApiError::Unlinked) => {
                    self.store.save_state(&st)?;
                    return Err(ApiError::Unlinked.into());
                }
                Err(_) => st.pending.push(a),
            }
        }
        self.store.save_state(&st)?;
        Ok(report)
    }

    /// An alert for a message, if the parent should be told about it under the family's rules.
    pub fn judge(&self, m: &Message, policy: &Policy) -> Option<Alert> {
        if m.text.trim().is_empty() {
            return None;
        }
        let v = topics::judge(self.classifier.classify(&m.text), &m.text);
        if !v.notify_parent() {
            return None;
        }
        let k = &policy.keyboard;
        if !m.from_me && !k.incoming {
            return None;
        }
        if v.level == Level::Wellbeing && !k.wellbeing {
            return None;
        }
        if m.from_me && v.level == Level::Alert && !k.alerts {
            return None;
        }
        Some(Alert {
            client_id: clip(&m.id, 64),
            kind: if m.from_me { "sent" } else { "incoming" }.into(),
            level: v.level.api().into(),
            score: v.score,
            reason: clip(&v.reason, 100),
            category: v.category,
            message: clip(&m.text, 2000),
            app_name: m.app_name.into(),
            app_package: m.app_package.into(),
            recipient: clip(&m.recipient(), 100),
            occurred_at: m.at * 1000,
        })
    }

    fn pictures(&self, backup: &Backup, m: &Message, count: &mut usize) -> Vec<Alert> {
        let Some(check) = &self.photos else { return vec![] };
        let mut out = Vec::new();
        for (i, a) in m.attachments.iter().enumerate().filter(|(_, a)| a.is_checkable_picture()) {
            if *count >= MAX_PICTURES {
                break;
            }
            let Ok(Some(data)) = backup.read(&a.domain, &a.path) else { continue };
            *count += 1;
            let Some(c) = check.chances(&data) else { continue };
            if PhotoCheck::nudity(&c) {
                out.push(Alert {
                    client_id: clip(&format!("ph-{i}-{}", m.id), 64),
                    kind: "photo".into(),
                    level: "alert".into(),
                    score: (c[1] + c[3]) as f64,
                    reason: "photo".into(),
                    category: None,
                    message: "A picture that may show nudity".into(),
                    app_name: m.app_name.into(),
                    app_package: m.app_package.into(),
                    recipient: clip(&m.recipient(), 100),
                    occurred_at: m.at * 1000,
                });
            }
        }
        out
    }
}

/// This computer's name, a short description, and its system ("Windows", "macOS", "Linux"), for the parent's
/// approval screen and the computer's page in ReThink.
pub fn this_computer() -> (String, String, String) {
    let name = gethostname::gethostname().to_string_lossy().trim().trim_end_matches(".local").to_string();
    let kind = match std::env::consts::OS {
        "macos" => "Mac",
        "windows" => "Windows PC",
        "linux" => "Linux computer",
        other => other,
    };
    let arch = match std::env::consts::ARCH {
        "aarch64" => "Arm",
        "x86_64" => "Intel/AMD",
        other => other,
    };
    let system = match std::env::consts::OS {
        "macos" => "macOS",
        "windows" => "Windows",
        "linux" => "Linux",
        other => other,
    };
    let name = if name.is_empty() { kind.to_string() } else { clip(&name, 60) };
    (name, format!("{kind} ({arch})"), system.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::api::Keyboard;

    fn msg(text: &str, from_me: bool) -> Message {
        Message {
            id: "im-1".into(),
            app_name: "Messages",
            app_package: "com.apple.MobileSMS",
            from_me,
            text: text.into(),
            at: 1_800_000_000,
            chat: "Jordan".into(),
            group: false,
            sender: None,
            attachments: vec![],
        }
    }

    fn checker() -> (Checker, tempfile::TempDir) {
        let tmp = tempfile::tempdir().unwrap();
        let store = Store::with_key(tmp.path(), [1u8; 32]).unwrap();
        (Checker::new(store, Api::at("http://127.0.0.1:9"), None), tmp)
    }

    #[test]
    fn follows_the_familys_rules() {
        let (c, _tmp) = checker();
        let all = Policy { keyboard: Keyboard { alerts: true, wellbeing: true, incoming: true, photos: true } };
        let a = c.judge(&msg("kys loser", true), &all).unwrap();
        assert_eq!((a.kind.as_str(), a.level.as_str(), a.recipient.as_str(), a.occurred_at), ("sent", "alert", "Jordan", 1_800_000_000_000));
        assert_eq!(c.judge(&msg("kys loser", false), &all).unwrap().kind, "incoming");
        assert_eq!(c.judge(&msg("send nudes", false), &all).unwrap().category.as_deref(), Some("sexual"));
        assert!(c.judge(&msg("see you at 5", true), &all).is_none());
        let defaults = Policy::defaults();
        assert!(c.judge(&msg("kys loser", false), &defaults).is_some(), "received messages are checked from the start");
        assert!(c.judge(&msg("kys loser", true), &defaults).is_some());
        let sent_only = Policy { keyboard: Keyboard { alerts: true, wellbeing: true, incoming: false, photos: true } };
        assert!(c.judge(&msg("kys loser", false), &sent_only).is_none());
        let no_alerts = Policy { keyboard: Keyboard { alerts: false, wellbeing: true, incoming: false, photos: false } };
        assert!(c.judge(&msg("kys loser", true), &no_alerts).is_none());
        assert_eq!(c.judge(&msg("i want to kill myself", true), &no_alerts).unwrap().level, "wellbeing");
    }

    #[test]
    fn describes_this_computer() {
        let (name, model, os) = this_computer();
        assert!(!name.is_empty() && model.contains('(') && !os.is_empty());
    }
}
