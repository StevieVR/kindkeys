//! Talking to the child's iPhone with idevice (MIT): trusting this computer, turning on encrypted backups and Wi-Fi,
//! and making a backup. Over a cable the first time; then over Wi-Fi, the way Finder and Apple Devices do.
//!
//! The computer needs Apple's device service for the cable: built into macOS; Apple Devices (or iTunes) on Windows;
//! usbmuxd on Linux. Over Wi-Fi it finds the iPhone itself.

use std::io::{Read, Write};
use std::net::IpAddr;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::time::Duration;

use idevice::lockdown::LockdownClient;
use idevice::mobilebackup2::{BackupDelegate, BackupProgress, DirEntryInfo, FsBackupDelegate, MobileBackup2Client};
use idevice::pairing_file::PairingFile;
use idevice::provider::{IdeviceProvider, TcpProvider};
use idevice::usbmuxd::{Connection, UsbmuxdAddr, UsbmuxdConnection};
use idevice::{IdeviceError, IdeviceService};

const LABEL: &str = "ReThink";

#[derive(Debug, thiserror::Error)]
pub enum PhoneError {
    #[error("Apple's iPhone service isn't running on this computer")]
    NoService,
    #[error("no iPhone is connected with a cable")]
    NoneConnected,
    #[error("more than one iPhone is connected: leave only your child's")]
    MoreThanOne,
    #[error("the iPhone isn't on the same Wi-Fi as this computer, or is asleep away from power")]
    NotFound,
    #[error("unlock the iPhone, then try again")]
    Locked,
    #[error("“Trust This Computer” was declined on the iPhone")]
    Declined,
    #[error("“Trust This Computer” wasn't answered on the iPhone")]
    NoAnswer,
    #[error("the iPhone no longer trusts this computer: connect it with a cable to set it up again")]
    NotTrusted,
    #[error("the iPhone's backups already have a password")]
    HasBackupPassword,
    #[error("this computer doesn't have room for the iPhone's backup")]
    NoRoom,
    #[error("the iPhone stopped answering: {0}")]
    Lost(String),
}

fn lost(e: IdeviceError) -> PhoneError {
    match e {
        IdeviceError::PasswordProtected => PhoneError::Locked,
        IdeviceError::UserDeniedPairing => PhoneError::Declined,
        IdeviceError::InvalidHostID => PhoneError::NotTrusted,
        other => PhoneError::Lost(other.to_string()),
    }
}

/// The child's iPhone as this computer knows it, once trusted.
#[derive(Clone)]
pub struct Paired {
    pub udid: String,
    pub name: String,
    pub ios: String,
    /// The pairing record: this computer's keys for the iPhone. Kept in the vault, never in plain files.
    pub record: Vec<u8>,
}

fn host_id() -> String {
    use rand::RngCore;
    let mut b = [0u8; 16];
    rand::thread_rng().fill_bytes(&mut b);
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let h: String = b.iter().map(|x| format!("{x:02X}")).collect();
    format!("{}-{}-{}-{}-{}", &h[..8], &h[8..12], &h[12..16], &h[16..20], &h[20..])
}

async fn mux() -> Result<UsbmuxdConnection, PhoneError> {
    UsbmuxdConnection::default().await.map_err(|_| PhoneError::NoService)
}

/// Trusts the one iPhone connected by cable. The iPhone asks "Trust This Computer?" and for its passcode:
/// [waiting] is called while it waits, so the window can say so.
pub async fn pair_by_cable(waiting: impl Fn(&str)) -> Result<Paired, PhoneError> {
    let mut m = mux().await?;
    let devices = m.get_devices().await.map_err(|_| PhoneError::NoService)?;
    let usb: Vec<_> = devices.into_iter().filter(|d| matches!(d.connection_type, Connection::Usb)).collect();
    let dev = match usb.len() {
        0 => return Err(PhoneError::NoneConnected),
        1 => usb.into_iter().next().unwrap(),
        _ => return Err(PhoneError::MoreThanOne),
    };
    let buid = mux().await?.get_buid().await.map_err(|_| PhoneError::NoService)?;
    let provider = dev.to_provider(UsbmuxdAddr::default(), LABEL);
    let mut record = None;
    // If this computer already trusts the iPhone (Finder or Apple Devices set it up), that pairing is used as it is.
    if let Ok(existing) = mux().await?.get_pair_record(&dev.udid).await {
        if let Ok(mut l) = LockdownClient::connect(&provider).await {
            if l.start_session(&existing).await.is_ok() {
                record = Some(existing);
            }
        }
    }
    let mut lockdown = LockdownClient::connect(&provider).await.map_err(lost)?;
    let host = host_id();
    let mut asked = false;
    // Up to 3 minutes for someone to unlock the iPhone and tap Trust.
    for _ in 0..90 {
        if record.is_some() {
            break;
        }
        match lockdown.pair_once(host.clone(), buid.clone(), Some(LABEL)).await {
            Ok(r) => {
                record = Some(r);
                break;
            }
            Err(IdeviceError::PairingDialogResponsePending) => {
                if !asked {
                    waiting("trust");
                    asked = true;
                }
            }
            Err(IdeviceError::PasswordProtected) => waiting("unlock"),
            Err(IdeviceError::UserDeniedPairing) => return Err(PhoneError::Declined),
            Err(e) => return Err(lost(e)),
        }
        tokio::time::sleep(Duration::from_secs(2)).await;
    }
    let mut record = record.ok_or(PhoneError::NoAnswer)?;
    record.udid = Some(dev.udid.clone());
    let bytes = record.serialize().map_err(lost)?;
    // So the computer's own device service knows the pairing too (it's what reaches the iPhone over the cable).
    let _ = mux().await?.save_pair_record(&dev.udid, bytes.clone()).await;
    let mut paired = Paired { udid: dev.udid.clone(), name: String::new(), ios: String::new(), record: bytes };
    let mut session = Session::open(&paired).await?;
    paired.name = session.value("DeviceName", None).await.unwrap_or_else(|| "iPhone".into());
    paired.ios = session.value("ProductVersion", None).await.unwrap_or_default();
    // So the iPhone can be checked over Wi-Fi from now on.
    session.lockdown.set_value("EnableWifiConnections", plist::Value::Boolean(true), Some("com.apple.mobile.wireless_lockdown")).await.map_err(lost)?;
    Ok(paired)
}

/// A way to reach the iPhone: by cable or over Wi-Fi.
pub struct Session {
    udid: String,
    provider: Arc<dyn IdeviceProvider>,
    lockdown: LockdownClient,
    pub over_wifi: bool,
}

impl Session {
    /// Finds the iPhone: by cable or Wi-Fi through the computer's device service, else on the Wi-Fi itself.
    pub async fn open(paired: &Paired) -> Result<Session, PhoneError> {
        let record = PairingFile::from_bytes(&paired.record).map_err(|_| PhoneError::NotTrusted)?;
        let mut found: Option<(Arc<dyn IdeviceProvider>, bool)> = None;
        if let Ok(mut m) = UsbmuxdConnection::default().await {
            if let Ok(devices) = m.get_devices().await {
                let mut mine: Vec<_> = devices.into_iter().filter(|d| d.udid == paired.udid).collect();
                // The cable first: it's faster. Over Wi-Fi the device service reaches it too.
                mine.sort_by_key(|d| !matches!(d.connection_type, Connection::Usb));
                if let Some(d) = mine.into_iter().next() {
                    let wifi = !matches!(d.connection_type, Connection::Usb);
                    found = Some((Arc::new(d.to_provider(UsbmuxdAddr::default(), LABEL)), wifi));
                }
            }
        }
        if found.is_none() {
            if let Some(ip) = crate::wifi::find(&record.wifi_mac_address, Duration::from_secs(8)).await {
                found = Some((Arc::new(tcp(ip, &record)), true));
            }
        }
        let (provider, over_wifi) = found.ok_or(PhoneError::NotFound)?;
        let mut lockdown = LockdownClient::connect(&*provider).await.map_err(lost)?;
        lockdown.start_session(&record).await.map_err(|e| match e {
            IdeviceError::InvalidHostID => PhoneError::NotTrusted,
            other => lost(other),
        })?;
        Ok(Session { udid: paired.udid.clone(), provider, lockdown, over_wifi })
    }

    async fn value(&mut self, key: &str, domain: Option<&str>) -> Option<String> {
        self.lockdown.get_value(Some(key), domain).await.ok().and_then(|v| v.as_string().map(|s| s.to_string()))
    }

    pub async fn name(&mut self) -> Option<String> {
        self.value("DeviceName", None).await
    }

    pub async fn ios_version(&mut self) -> Option<String> {
        self.value("ProductVersion", None).await
    }

    /// Whether the iPhone encrypts its backups (and so has a backup password).
    pub async fn backups_encrypted(&mut self) -> Result<bool, PhoneError> {
        let v = self.lockdown.get_value(Some("WillEncrypt"), Some("com.apple.mobile.backup")).await.map_err(lost)?;
        Ok(v.as_boolean().unwrap_or(false))
    }

    /// Turns on encrypted backups with [password]. The iPhone asks for its passcode to allow it.
    pub async fn set_backup_password(&mut self, root: &Path, password: &str) -> Result<(), PhoneError> {
        if self.backups_encrypted().await? {
            return Err(PhoneError::HasBackupPassword);
        }
        let mut mb = MobileBackup2Client::connect(&*self.provider).await.map_err(lost)?;
        mb.change_password_from_path(root, None, Some(password), &FsBackupDelegate).await.map_err(lost)?;
        Ok(())
    }

    /// Backs the iPhone up into [root] (an encrypted copy, updated each time). [progress] gets 0 to 100.
    pub async fn backup(&mut self, root: &Path, progress: Arc<dyn Fn(f64) + Send + Sync>) -> Result<PathBuf, PhoneError> {
        std::fs::create_dir_all(root).map_err(|e| PhoneError::Lost(e.to_string()))?;
        let mut mb = MobileBackup2Client::connect(&*self.provider).await.map_err(lost)?;
        let delegate = Progress { fs: FsBackupDelegate, progress };
        mb.backup_from_path(root, Some(&self.udid), None, &delegate).await.map_err(|e| match e {
            e if e.to_string().to_lowercase().contains("space") => PhoneError::NoRoom,
            other => lost(other),
        })?;
        Ok(root.join(&self.udid))
    }
}

fn tcp(ip: IpAddr, record: &PairingFile) -> TcpProvider {
    TcpProvider { addr: ip, scope_id: None, pairing_file: record.clone(), label: LABEL.into() }
}

/// Writes the backup with idevice's own file handling, and says how far it has got.
struct Progress {
    fs: FsBackupDelegate,
    progress: Arc<dyn Fn(f64) + Send + Sync>,
}

type Fut<'a, T> = Pin<Box<dyn std::future::Future<Output = T> + Send + 'a>>;

impl BackupDelegate for Progress {
    fn get_free_disk_space(&self, path: &Path) -> u64 {
        self.fs.get_free_disk_space(path)
    }
    fn open_file_read<'a>(&'a self, path: &'a Path) -> Fut<'a, Result<Box<dyn Read + Send>, IdeviceError>> {
        self.fs.open_file_read(path)
    }
    fn create_file_write<'a>(&'a self, path: &'a Path) -> Fut<'a, Result<Box<dyn Write + Send>, IdeviceError>> {
        self.fs.create_file_write(path)
    }
    fn create_dir_all<'a>(&'a self, path: &'a Path) -> Fut<'a, Result<(), IdeviceError>> {
        self.fs.create_dir_all(path)
    }
    fn remove<'a>(&'a self, path: &'a Path) -> Fut<'a, Result<(), IdeviceError>> {
        self.fs.remove(path)
    }
    fn rename<'a>(&'a self, from: &'a Path, to: &'a Path) -> Fut<'a, Result<(), IdeviceError>> {
        self.fs.rename(from, to)
    }
    fn copy<'a>(&'a self, src: &'a Path, dst: &'a Path) -> Fut<'a, Result<(), IdeviceError>> {
        self.fs.copy(src, dst)
    }
    fn exists<'a>(&'a self, path: &'a Path) -> Fut<'a, bool> {
        self.fs.exists(path)
    }
    fn is_dir<'a>(&'a self, path: &'a Path) -> Fut<'a, bool> {
        self.fs.is_dir(path)
    }
    fn list_dir<'a>(&'a self, path: &'a Path) -> Fut<'a, Result<Vec<DirEntryInfo>, IdeviceError>> {
        self.fs.list_dir(path)
    }
    fn on_progress(&self, p: BackupProgress) {
        if p.overall_progress >= 0.0 {
            (self.progress)(p.overall_progress.min(100.0));
        }
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn host_ids_look_like_apples() {
        let id = super::host_id();
        assert_eq!(id.len(), 36);
        assert_eq!(id.matches('-').count(), 4);
        assert!(id.chars().all(|c| c == '-' || c.is_ascii_hexdigit() && !c.is_ascii_lowercase()));
        assert_ne!(id, super::host_id());
    }
}
