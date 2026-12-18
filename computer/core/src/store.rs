//! What this computer keeps: its settings and progress (state.json), and its secrets (vault.bin), each in the app's
//! own folder. The secrets (the key that links it to ReThink, the iPhone's backup password and its pairing record) are
//! encrypted with a key kept in the computer's own keychain (Keychain, Credential Manager, Secret Service), or, where
//! there's none, in a file only this user can read.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use aes_gcm::aead::{Aead, KeyInit};
use aes_gcm::{Aes256Gcm, Nonce};
use rand::RngCore;
use serde::{Deserialize, Serialize};

use crate::api::{Alert, Policy};

/// The folder name, in one place (the app is to be renamed before release).
pub const APP_DIR: &str = "ReThink";
const KEYCHAIN_SERVICE: &str = "ReThink for Computers";

#[derive(Clone, Debug, Default, Serialize, Deserialize, PartialEq)]
pub struct Iphone {
    pub udid: String,
    pub name: String,
    pub ios: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct State {
    pub child_name: Option<String>,
    /// A code claimed and waiting for the parent's approval.
    pub claim_id: Option<String>,
    pub iphone: Option<Iphone>,
    pub policy: Option<Policy>,
    pub policy_version: Option<i64>,
    /// Unix seconds of the last check that reached the iPhone.
    pub last_check: Option<i64>,
    pub last_attempt: Option<i64>,
    pub last_error: Option<String>,
    /// How far each app's messages have been read (Unix seconds).
    pub cursors: HashMap<String, i64>,
    /// Alerts already sent (client id → when), so an overlap between checks doesn't send one twice.
    pub reported: HashMap<String, i64>,
    /// Alerts that couldn't be sent yet.
    pub pending: Vec<Alert>,
}

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default)]
pub struct Secrets {
    pub device_token: Option<String>,
    pub claim_token: Option<String>,
    pub backup_password: Option<String>,
    pub pairing: Option<Vec<u8>>,
}

#[derive(Debug, thiserror::Error)]
pub enum StoreError {
    #[error("couldn't save ReThink's settings: {0}")]
    Io(#[from] std::io::Error),
    #[error("ReThink's saved secrets can't be read on this computer")]
    Locked,
}

pub struct Store {
    dir: PathBuf,
    key: [u8; 32],
}

impl Store {
    /// The app's folder for this user: %LOCALAPPDATA%\ReThink, ~/Library/Application Support/ReThink or
    /// ~/.local/share/ReThink.
    pub fn default_dir() -> PathBuf {
        dirs::data_local_dir().unwrap_or_else(std::env::temp_dir).join(APP_DIR)
    }

    pub fn open(dir: &Path) -> Result<Store, StoreError> {
        std::fs::create_dir_all(dir)?;
        let key = vault_key(dir)?;
        Ok(Store { dir: dir.to_path_buf(), key })
    }

    /// Only for tests: a store whose key isn't in the keychain.
    pub fn with_key(dir: &Path, key: [u8; 32]) -> Result<Store, StoreError> {
        std::fs::create_dir_all(dir)?;
        Ok(Store { dir: dir.to_path_buf(), key })
    }

    pub fn dir(&self) -> &Path {
        &self.dir
    }

    /// Where the iPhone's (encrypted) backups go.
    pub fn backups(&self) -> PathBuf {
        self.dir.join("Backups")
    }

    /// A private folder for files read out of a backup during a check, emptied after each one.
    pub fn work(&self) -> PathBuf {
        self.dir.join("Work")
    }

    pub fn state(&self) -> State {
        std::fs::read(self.dir.join("state.json")).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }

    pub fn save_state(&self, s: &State) -> Result<(), StoreError> {
        write_atomic(&self.dir.join("state.json"), &serde_json::to_vec_pretty(s).expect("state as JSON"))
    }

    pub fn secrets(&self) -> Result<Secrets, StoreError> {
        let Ok(data) = std::fs::read(self.dir.join("vault.bin")) else { return Ok(Secrets::default()) };
        if data.len() < 12 {
            return Err(StoreError::Locked);
        }
        let cipher = Aes256Gcm::new_from_slice(&self.key).expect("a 32-byte key");
        let plain = cipher.decrypt(Nonce::from_slice(&data[..12]), &data[12..]).map_err(|_| StoreError::Locked)?;
        serde_json::from_slice(&plain).map_err(|_| StoreError::Locked)
    }

    pub fn save_secrets(&self, s: &Secrets) -> Result<(), StoreError> {
        let mut nonce = [0u8; 12];
        rand::thread_rng().fill_bytes(&mut nonce);
        let cipher = Aes256Gcm::new_from_slice(&self.key).expect("a 32-byte key");
        let sealed = cipher.encrypt(Nonce::from_slice(&nonce), serde_json::to_vec(s).expect("secrets as JSON").as_slice()).expect("encrypting");
        let mut out = nonce.to_vec();
        out.extend(sealed);
        write_atomic(&self.dir.join("vault.bin"), &out)
    }

    /// Forgets everything: used when this computer is unlinked. The backups go too.
    pub fn erase(&self) -> Result<(), StoreError> {
        for f in ["state.json", "vault.bin"] {
            let _ = std::fs::remove_file(self.dir.join(f));
        }
        let _ = std::fs::remove_dir_all(self.backups());
        let _ = std::fs::remove_dir_all(self.work());
        Ok(())
    }
}

fn write_atomic(path: &Path, data: &[u8]) -> Result<(), StoreError> {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, data)?;
    restrict(&tmp);
    std::fs::rename(&tmp, path)?;
    Ok(())
}

/// Only this user may read it (on Windows the app's folder already is this user's alone).
fn restrict(_path: &Path) {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = std::fs::set_permissions(_path, std::fs::Permissions::from_mode(0o600));
    }
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|x| format!("{x:02x}")).collect()
}

fn unhex(s: &str) -> Option<[u8; 32]> {
    let s = s.trim();
    if s.len() != 64 {
        return None;
    }
    let mut out = [0u8; 32];
    for (i, o) in out.iter_mut().enumerate() {
        *o = u8::from_str_radix(&s[2 * i..2 * i + 2], 16).ok()?;
    }
    Some(out)
}

/// The key for vault.bin: from the keychain, made the first time. Without a keychain, a file beside it.
fn vault_key(dir: &Path) -> Result<[u8; 32], StoreError> {
    let file = dir.join("vault.key");
    if let Some(k) = std::fs::read_to_string(&file).ok().and_then(|s| unhex(&s)) {
        return Ok(k);
    }
    let user = format!("vault-{}", hex(&sha2_short(dir.to_string_lossy().as_bytes())));
    if let Ok(entry) = keyring::Entry::new(KEYCHAIN_SERVICE, &user) {
        match entry.get_password() {
            Ok(s) => {
                if let Some(k) = unhex(&s) {
                    return Ok(k);
                }
            }
            Err(keyring::Error::NoEntry) => {
                let mut k = [0u8; 32];
                rand::thread_rng().fill_bytes(&mut k);
                if entry.set_password(&hex(&k)).is_ok() && entry.get_password().ok().and_then(|s| unhex(&s)) == Some(k) {
                    return Ok(k);
                }
            }
            Err(_) => {}
        }
    }
    // No keychain: a file only this user can read.
    if dir.join("vault.bin").exists() {
        return Err(StoreError::Locked);
    }
    let mut k = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut k);
    write_atomic(&file, hex(&k).as_bytes())?;
    Ok(k)
}

fn sha2_short(b: &[u8]) -> Vec<u8> {
    use sha2::Digest;
    sha2::Sha256::digest(b)[..8].to_vec()
}

/// A long random password for the iPhone's backups: kept in the vault, never shown.
pub fn new_backup_password() -> String {
    let mut b = [0u8; 24];
    rand::thread_rng().fill_bytes(&mut b);
    hex(&b)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn secrets_round_trip_and_stay_sealed() {
        let tmp = tempfile::tempdir().unwrap();
        let store = Store::with_key(tmp.path(), [3u8; 32]).unwrap();
        assert!(store.secrets().unwrap().device_token.is_none());
        let s = Secrets { device_token: Some("d_secret".into()), pairing: Some(vec![1, 2, 3]), ..Default::default() };
        store.save_secrets(&s).unwrap();
        let back = store.secrets().unwrap();
        assert_eq!(back.device_token.as_deref(), Some("d_secret"));
        assert_eq!(back.pairing, Some(vec![1, 2, 3]));
        let raw = std::fs::read(tmp.path().join("vault.bin")).unwrap();
        assert!(!raw.windows(8).any(|w| w == b"d_secret"));
        let other = Store::with_key(tmp.path(), [4u8; 32]).unwrap();
        assert!(matches!(other.secrets(), Err(StoreError::Locked)));
    }

    #[test]
    fn state_round_trips() {
        let tmp = tempfile::tempdir().unwrap();
        let store = Store::with_key(tmp.path(), [3u8; 32]).unwrap();
        let mut st = store.state();
        st.child_name = Some("Alex".into());
        st.cursors.insert("im".into(), 5);
        store.save_state(&st).unwrap();
        let back = store.state();
        assert_eq!(back.child_name.as_deref(), Some("Alex"));
        assert_eq!(back.cursors.get("im"), Some(&5));
        store.erase().unwrap();
        assert!(store.state().child_name.is_none());
    }

    #[test]
    fn passwords_are_long_and_different() {
        let a = new_backup_password();
        assert_eq!(a.len(), 48);
        assert_ne!(a, new_backup_password());
    }
}
