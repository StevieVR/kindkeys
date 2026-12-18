//! Reading an iPhone backup, as Finder, Apple Devices and iTunes make them, encrypted or not.
//!
//! An encrypted backup has a keybag (Manifest.plist's BackupKeyBag) whose class keys are wrapped with a key made from
//! the backup password. Manifest.db, the list of files, is encrypted with a key wrapped by one of them; each file with
//! its own key, kept in its Manifest.db row. Everything is read here, on the parent's computer.

use std::collections::HashMap;
use std::io::Cursor;
use std::path::{Path, PathBuf};

use aes::cipher::{generic_array::GenericArray, BlockDecrypt, BlockEncrypt, KeyInit};
use aes::Aes256;
use rusqlite::{Connection, OpenFlags, OptionalExtension};

#[derive(Debug, thiserror::Error)]
pub enum BackupError {
    #[error("the backup is missing or unreadable: {0}")]
    Missing(String),
    #[error("the backup password is wrong")]
    WrongPassword,
    #[error("the backup is encrypted, and no password was given")]
    NeedsPassword,
    #[error("the backup is damaged: {0}")]
    Damaged(String),
    #[error(transparent)]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Sql(#[from] rusqlite::Error),
}

type Result<T> = std::result::Result<T, BackupError>;

/// A backup opened for reading. Its decrypted file list lives in [work] (the app's own folder) until dropped.
pub struct Backup {
    dir: PathBuf,
    keys: Option<HashMap<u32, [u8; 32]>>,
    manifest: Connection,
    _manifest_file: Option<tempfile::NamedTempFile>,
}

impl Backup {
    /// Opens the backup in [dir] (the folder named after the iPhone's UDID). [work] is a private folder for the
    /// decrypted file list.
    pub fn open(dir: &Path, password: Option<&str>, work: &Path) -> Result<Backup> {
        let info = plist::Value::from_file(dir.join("Manifest.plist")).map_err(|e| BackupError::Missing(e.to_string()))?;
        let info = info.as_dictionary().ok_or_else(|| BackupError::Damaged("Manifest.plist".into()))?;
        let encrypted = info.get("IsEncrypted").and_then(|v| v.as_boolean()).unwrap_or(false);
        let db_path = dir.join("Manifest.db");
        if !encrypted {
            let manifest = Connection::open_with_flags(&db_path, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
            return Ok(Backup { dir: dir.to_path_buf(), keys: None, manifest, _manifest_file: None });
        }
        let password = password.ok_or(BackupError::NeedsPassword)?;
        let bag = info.get("BackupKeyBag").and_then(|v| v.as_data()).ok_or_else(|| BackupError::Damaged("no keybag".into()))?;
        let keys = Keybag::parse(bag).unlock(password)?;
        let mkey = info.get("ManifestKey").and_then(|v| v.as_data()).ok_or_else(|| BackupError::Damaged("no manifest key".into()))?;
        if mkey.len() < 4 + 40 {
            return Err(BackupError::Damaged("manifest key".into()));
        }
        let class = u32::from_le_bytes([mkey[0], mkey[1], mkey[2], mkey[3]]);
        let class_key = keys.get(&class).ok_or_else(|| BackupError::Damaged(format!("no class key {class}")))?;
        let key = aes_unwrap(class_key, &mkey[4..]).ok_or(BackupError::WrongPassword)?;
        let mut data = cbc_decrypt(&to32(&key)?, &std::fs::read(&db_path)?);
        unpad(&mut data);
        if !data.starts_with(b"SQLite format 3\0") {
            return Err(BackupError::WrongPassword);
        }
        std::fs::create_dir_all(work)?;
        let tmp = tempfile::Builder::new().prefix("manifest").suffix(".db").tempfile_in(work)?;
        std::fs::write(tmp.path(), &data)?;
        let manifest = Connection::open_with_flags(tmp.path(), OpenFlags::SQLITE_OPEN_READ_ONLY)?;
        Ok(Backup { dir: dir.to_path_buf(), keys: Some(keys), manifest, _manifest_file: Some(tmp) })
    }

    pub fn encrypted(&self) -> bool {
        self.keys.is_some()
    }

    /// A file's contents, decrypted, or None if the backup doesn't have it.
    pub fn read(&self, domain: &str, path: &str) -> Result<Option<Vec<u8>>> {
        let row: Option<(String, Option<Vec<u8>>)> = self
            .manifest
            .query_row(
                "SELECT fileID, file FROM Files WHERE domain = ?1 AND relativePath = ?2 AND flags = 1",
                [domain, path],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        let Some((id, meta)) = row else { return Ok(None) };
        if id.len() < 2 {
            return Ok(None);
        }
        let on_disk = self.dir.join(&id[..2]).join(&id);
        if !on_disk.exists() {
            return Ok(None);
        }
        let raw = std::fs::read(on_disk)?;
        let Some(keys) = &self.keys else { return Ok(Some(raw)) };
        let meta = FileMeta::parse(&meta.unwrap_or_default()).ok_or_else(|| BackupError::Damaged(format!("{domain} {path}")))?;
        let Some(wrapped) = meta.key else { return Ok(Some(raw)) };
        if wrapped.len() < 4 + 40 {
            return Err(BackupError::Damaged(format!("{domain} {path}")));
        }
        let class = u32::from_le_bytes([wrapped[0], wrapped[1], wrapped[2], wrapped[3]]);
        let Some(class_key) = keys.get(&class) else { return Ok(None) }; // a class that can't leave the iPhone
        let key = aes_unwrap(class_key, &wrapped[4..]).ok_or_else(|| BackupError::Damaged(format!("{domain} {path}")))?;
        let mut data = cbc_decrypt(&to32(&key)?, &raw);
        match meta.size {
            Some(size) if (size as usize) <= data.len() => data.truncate(size as usize),
            _ => unpad(&mut data),
        }
        Ok(Some(data))
    }

    /// Writes a file to [dest] (for SQLite databases, which need a path). Returns false if the backup doesn't have it.
    pub fn extract(&self, domain: &str, path: &str, dest: &Path) -> Result<bool> {
        match self.read(domain, path)? {
            Some(data) => {
                std::fs::write(dest, data)?;
                Ok(true)
            }
            None => Ok(false),
        }
    }

    /// The device's name and iOS version, from Info.plist.
    pub fn device_info(&self) -> (Option<String>, Option<String>) {
        let Ok(v) = plist::Value::from_file(self.dir.join("Info.plist")) else { return (None, None) };
        let d = v.as_dictionary();
        let get = |k: &str| d.and_then(|d| d.get(k)).and_then(|v| v.as_string()).map(|s| s.to_string());
        (get("Device Name"), get("Product Version"))
    }
}

/// A Manifest.db row's metadata: an NSKeyedArchiver plist with the file's size and (encrypted) key.
struct FileMeta {
    size: Option<u64>,
    key: Option<Vec<u8>>,
}

impl FileMeta {
    fn parse(blob: &[u8]) -> Option<FileMeta> {
        if blob.is_empty() {
            return Some(FileMeta { size: None, key: None });
        }
        let v = plist::Value::from_reader(Cursor::new(blob)).ok()?;
        let d = v.as_dictionary()?;
        let objects = d.get("$objects")?.as_array()?;
        let uid = |v: &plist::Value| match v {
            plist::Value::Uid(u) => Some(u.get() as usize),
            _ => None,
        };
        let root = objects.get(uid(d.get("$top")?.as_dictionary()?.get("root")?)?)?.as_dictionary()?;
        let size = root.get("Size").and_then(|v| v.as_unsigned_integer());
        let key = root
            .get("EncryptionKey")
            .and_then(uid)
            .and_then(|i| objects.get(i))
            .and_then(|o| o.as_dictionary())
            .and_then(|o| o.get("NS.data"))
            .and_then(|v| v.as_data())
            .map(|b| b.to_vec());
        Some(FileMeta { size, key })
    }
}

/// The backup keybag: a list of 4-letter tags, lengths and values.
struct Keybag {
    attrs: HashMap<String, Vec<u8>>,
    class_keys: Vec<ClassKey>,
}

#[derive(Default)]
struct ClassKey {
    class: u32,
    wrap: u32,
    wrapped: Option<Vec<u8>>,
}

const WRAP_PASSCODE: u32 = 2;

fn be32(v: &[u8]) -> u32 {
    if v.len() == 4 {
        u32::from_be_bytes([v[0], v[1], v[2], v[3]])
    } else {
        0
    }
}

impl Keybag {
    fn parse(data: &[u8]) -> Keybag {
        let mut attrs = HashMap::new();
        let mut class_keys = Vec::new();
        let mut current: Option<ClassKey> = None;
        let (mut seen_uuid, mut seen_wrap) = (false, false);
        let mut i = 0;
        while i + 8 <= data.len() {
            let tag = String::from_utf8_lossy(&data[i..i + 4]).to_string();
            let len = be32(&data[i + 4..i + 8]) as usize;
            let end = (i + 8 + len).min(data.len());
            let v = &data[i + 8..end];
            i = end;
            match tag.as_str() {
                "UUID" if !seen_uuid => seen_uuid = true,
                "WRAP" if !seen_wrap => seen_wrap = true,
                "UUID" => {
                    if let Some(c) = current.take() {
                        class_keys.push(c);
                    }
                    current = Some(ClassKey::default());
                }
                "CLAS" | "WRAP" | "WPKY" | "KTYP" | "PBKY" if current.is_some() => {
                    let c = current.as_mut().unwrap();
                    match tag.as_str() {
                        "CLAS" => c.class = be32(v),
                        "WRAP" => c.wrap = be32(v),
                        "WPKY" => c.wrapped = Some(v.to_vec()),
                        _ => {}
                    }
                }
                _ => {
                    attrs.insert(tag, v.to_vec());
                }
            }
        }
        if let Some(c) = current.take() {
            class_keys.push(c);
        }
        Keybag { attrs, class_keys }
    }

    /// The class keys the password opens. Takes a few seconds: Apple makes guessing slow on purpose.
    fn unlock(&self, password: &str) -> Result<HashMap<u32, [u8; 32]>> {
        let salt = self.attrs.get("SALT").ok_or_else(|| BackupError::Damaged("keybag salt".into()))?;
        let iter = be32(self.attrs.get("ITER").map(|v| v.as_slice()).unwrap_or(&[]));
        // Since iOS 10.2 the password goes through PBKDF2-SHA256 first.
        let first = match (self.attrs.get("DPSL"), self.attrs.get("DPIC")) {
            (Some(dpsl), Some(dpic)) => {
                let mut out = [0u8; 32];
                pbkdf2::pbkdf2_hmac::<sha2::Sha256>(password.as_bytes(), dpsl, be32(dpic), &mut out);
                out.to_vec()
            }
            _ => password.as_bytes().to_vec(),
        };
        let mut passcode_key = [0u8; 32];
        pbkdf2::pbkdf2_hmac::<sha1::Sha1>(&first, salt, iter.max(1), &mut passcode_key);
        let mut keys = HashMap::new();
        for c in &self.class_keys {
            let Some(wrapped) = &c.wrapped else { continue };
            if c.wrap & WRAP_PASSCODE == 0 {
                continue;
            }
            let key = aes_unwrap(&passcode_key, wrapped).ok_or(BackupError::WrongPassword)?;
            // Keys also wrapped by the iPhone's own hardware key never leave it.
            if c.wrap == WRAP_PASSCODE {
                keys.insert(c.class, to32(&key)?);
            }
        }
        if keys.is_empty() {
            return Err(BackupError::WrongPassword);
        }
        Ok(keys)
    }
}

fn to32(k: &[u8]) -> Result<[u8; 32]> {
    k.try_into().map_err(|_| BackupError::Damaged("key size".into()))
}

const IV: u64 = 0xA6A6_A6A6_A6A6_A6A6;

/// AES key unwrap (RFC 3394), or None if the key is wrong.
pub(crate) fn aes_unwrap(kek: &[u8; 32], wrapped: &[u8]) -> Option<Vec<u8>> {
    if wrapped.len() < 24 || wrapped.len() % 8 != 0 {
        return None;
    }
    let cipher = Aes256::new(GenericArray::from_slice(kek));
    let n = wrapped.len() / 8 - 1;
    let mut a = u64::from_be_bytes(wrapped[..8].try_into().ok()?);
    let mut r: Vec<[u8; 8]> = (0..n).map(|i| wrapped[8 * (i + 1)..8 * (i + 2)].try_into().unwrap()).collect();
    for j in (0..6).rev() {
        for i in (1..=n).rev() {
            let t = (n * j + i) as u64;
            let mut block = [0u8; 16];
            block[..8].copy_from_slice(&(a ^ t).to_be_bytes());
            block[8..].copy_from_slice(&r[i - 1]);
            let mut b = GenericArray::clone_from_slice(&block);
            cipher.decrypt_block(&mut b);
            a = u64::from_be_bytes(b[..8].try_into().unwrap());
            r[i - 1].copy_from_slice(&b[8..]);
        }
    }
    if a != IV {
        return None;
    }
    Some(r.concat())
}

/// AES key wrap (RFC 3394): only for making test backups.
#[cfg(test)]
pub(crate) fn aes_wrap(kek: &[u8; 32], key: &[u8]) -> Vec<u8> {
    let cipher = Aes256::new(GenericArray::from_slice(kek));
    let n = key.len() / 8;
    let mut a = IV;
    let mut r: Vec<[u8; 8]> = key.chunks_exact(8).map(|c| c.try_into().unwrap()).collect();
    for j in 0..6 {
        for i in 1..=n {
            let mut block = [0u8; 16];
            block[..8].copy_from_slice(&a.to_be_bytes());
            block[8..].copy_from_slice(&r[i - 1]);
            let mut b = GenericArray::clone_from_slice(&block);
            cipher.encrypt_block(&mut b);
            a = u64::from_be_bytes(b[..8].try_into().unwrap()) ^ (n * j + i) as u64;
            r[i - 1].copy_from_slice(&b[8..]);
        }
    }
    let mut out = a.to_be_bytes().to_vec();
    out.extend(r.concat());
    out
}

/// AES-256-CBC with a zero IV, as backups use. A trailing part block (there shouldn't be one) is dropped.
pub(crate) fn cbc_decrypt(key: &[u8; 32], data: &[u8]) -> Vec<u8> {
    let cipher = Aes256::new(GenericArray::from_slice(key));
    let mut out = Vec::with_capacity(data.len());
    let mut prev = [0u8; 16];
    for chunk in data.chunks_exact(16) {
        let mut b = GenericArray::clone_from_slice(chunk);
        cipher.decrypt_block(&mut b);
        for k in 0..16 {
            out.push(b[k] ^ prev[k]);
        }
        prev.copy_from_slice(chunk);
    }
    out
}

#[cfg(test)]
pub(crate) fn cbc_encrypt(key: &[u8; 32], data: &[u8]) -> Vec<u8> {
    let cipher = Aes256::new(GenericArray::from_slice(key));
    let mut padded = data.to_vec();
    let pad = 16 - padded.len() % 16;
    padded.extend(std::iter::repeat(pad as u8).take(pad));
    let mut out = Vec::with_capacity(padded.len());
    let mut prev = [0u8; 16];
    for chunk in padded.chunks_exact(16) {
        let mut block = [0u8; 16];
        for k in 0..16 {
            block[k] = chunk[k] ^ prev[k];
        }
        let mut b = GenericArray::clone_from_slice(&block);
        cipher.encrypt_block(&mut b);
        prev.copy_from_slice(&b);
        out.extend_from_slice(&b);
    }
    out
}

/// Takes PKCS#7 padding off, if it's there.
fn unpad(data: &mut Vec<u8>) {
    if let Some(&n) = data.last() {
        let n = n as usize;
        if (1..=16).contains(&n) && n <= data.len() && data[data.len() - n..].iter().all(|&b| b as usize == n) {
            data.truncate(data.len() - n);
        }
    }
}

#[cfg(test)]
pub(crate) mod testing {
    //! Makes small backups, encrypted like an iPhone's, to test reading them.
    use super::*;

    fn tlv(out: &mut Vec<u8>, tag: &str, v: &[u8]) {
        out.extend_from_slice(tag.as_bytes());
        out.extend_from_slice(&(v.len() as u32).to_be_bytes());
        out.extend_from_slice(v);
    }

    fn file_meta(size: u64, key: Option<&[u8]>) -> Vec<u8> {
        use plist::{Dictionary, Uid, Value};
        let mut root = Dictionary::new();
        root.insert("Size".into(), Value::Integer(size.into()));
        root.insert("ProtectionClass".into(), Value::Integer(3.into()));
        root.insert("$class".into(), Value::Uid(Uid::new(3)));
        let mut objects = vec![Value::String("$null".into())];
        if let Some(key) = key {
            root.insert("EncryptionKey".into(), Value::Uid(Uid::new(2)));
            objects.push(Value::Dictionary(root));
            let mut data = Dictionary::new();
            data.insert("NS.data".into(), Value::Data(key.to_vec()));
            objects.push(Value::Dictionary(data));
        } else {
            objects.push(Value::Dictionary(root));
        }
        let mut top = Dictionary::new();
        top.insert("root".into(), Value::Uid(Uid::new(1)));
        let mut d = Dictionary::new();
        d.insert("$archiver".into(), Value::String("NSKeyedArchiver".into()));
        d.insert("$objects".into(), Value::Array(objects));
        d.insert("$top".into(), Value::Dictionary(top));
        let mut out = Vec::new();
        Value::Dictionary(d).to_writer_binary(&mut out).unwrap();
        out
    }

    /// A backup in [dir] holding [files] (domain, path, contents), encrypted with [password] if given.
    pub fn make(dir: &Path, password: Option<&str>, files: &[(&str, &str, &[u8])]) {
        std::fs::create_dir_all(dir).unwrap();
        let class_key = [7u8; 32];
        let manifest_key = [9u8; 32];
        let file_key = [11u8; 32];
        let mut info = plist::Dictionary::new();
        info.insert("IsEncrypted".into(), plist::Value::Boolean(password.is_some()));
        let db_path = dir.join(if password.is_some() { "plain.db" } else { "Manifest.db" });
        let db = Connection::open(&db_path).unwrap();
        db.execute_batch("CREATE TABLE Files (fileID TEXT PRIMARY KEY, domain TEXT, relativePath TEXT, flags INTEGER, file BLOB)").unwrap();
        for (n, (domain, path, data)) in files.iter().enumerate() {
            let id = format!("{:02x}{:038x}", n + 16, n);
            std::fs::create_dir_all(dir.join(&id[..2])).unwrap();
            let (stored, meta) = match password {
                Some(_) => {
                    let mut wrapped = 3u32.to_le_bytes().to_vec();
                    wrapped.extend(aes_wrap(&class_key, &file_key));
                    (cbc_encrypt(&file_key, data), file_meta(data.len() as u64, Some(&wrapped)))
                }
                None => (data.to_vec(), file_meta(data.len() as u64, None)),
            };
            std::fs::write(dir.join(&id[..2]).join(&id), stored).unwrap();
            db.execute("INSERT INTO Files VALUES (?1, ?2, ?3, 1, ?4)", rusqlite::params![id, domain, path, meta]).unwrap();
        }
        drop(db);
        if let Some(password) = password {
            // A small iteration count, so the test is quick; iPhones use 10,000,000 and 10,000.
            let (dpsl, salt) = ([1u8; 20], [2u8; 20]);
            let mut first = [0u8; 32];
            pbkdf2::pbkdf2_hmac::<sha2::Sha256>(password.as_bytes(), &dpsl, 10, &mut first);
            let mut pk = [0u8; 32];
            pbkdf2::pbkdf2_hmac::<sha1::Sha1>(&first, &salt, 10, &mut pk);
            let mut bag = Vec::new();
            tlv(&mut bag, "VERS", &4u32.to_be_bytes());
            tlv(&mut bag, "TYPE", &1u32.to_be_bytes());
            tlv(&mut bag, "UUID", &[0u8; 16]);
            tlv(&mut bag, "HMCK", &[0u8; 40]);
            tlv(&mut bag, "WRAP", &1u32.to_be_bytes());
            tlv(&mut bag, "SALT", &salt);
            tlv(&mut bag, "ITER", &10u32.to_be_bytes());
            tlv(&mut bag, "DPWT", &1u32.to_be_bytes());
            tlv(&mut bag, "DPIC", &10u32.to_be_bytes());
            tlv(&mut bag, "DPSL", &dpsl);
            for class in [3u32, 4] {
                tlv(&mut bag, "UUID", &[class as u8; 16]);
                tlv(&mut bag, "CLAS", &class.to_be_bytes());
                tlv(&mut bag, "WRAP", &WRAP_PASSCODE.to_be_bytes());
                tlv(&mut bag, "KTYP", &0u32.to_be_bytes());
                let key = if class == 3 { class_key } else { [8u8; 32] };
                tlv(&mut bag, "WPKY", &aes_wrap(&pk, &key));
            }
            // A key only the iPhone itself could open, which is skipped.
            tlv(&mut bag, "UUID", &[5u8; 16]);
            tlv(&mut bag, "CLAS", &5u32.to_be_bytes());
            tlv(&mut bag, "WRAP", &3u32.to_be_bytes());
            tlv(&mut bag, "WPKY", &aes_wrap(&pk, &[1u8; 32]));
            info.insert("BackupKeyBag".into(), plist::Value::Data(bag));
            let mut mk = 3u32.to_le_bytes().to_vec();
            mk.extend(aes_wrap(&class_key, &manifest_key));
            info.insert("ManifestKey".into(), plist::Value::Data(mk));
            let plain = std::fs::read(&db_path).unwrap();
            std::fs::write(dir.join("Manifest.db"), cbc_encrypt(&manifest_key, &plain)).unwrap();
            std::fs::remove_file(db_path).unwrap();
        }
        plist::Value::Dictionary(info).to_file_binary(dir.join("Manifest.plist")).unwrap();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn key_wrap_matches_rfc_3394() {
        // RFC 3394 4.6: a 256-bit key wrapped with a 256-bit key.
        let kek: [u8; 32] = (0u8..32).collect::<Vec<_>>().try_into().unwrap();
        let key: Vec<u8> = [0x00u8, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77, 0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD, 0xEE, 0xFF, 0x00, 0x01,
            0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F]
            .to_vec();
        let wrapped = aes_wrap(&kek, &key);
        let want = "28c9f404c4b810f4cbccb35cfb87f8263f5786e2d80ed326cbc7f0e71a99f43bfb988b9b7a02dd21";
        assert_eq!(wrapped.iter().map(|b| format!("{b:02x}")).collect::<String>(), want);
        assert_eq!(aes_unwrap(&kek, &wrapped).unwrap(), key);
        let mut wrong = kek;
        wrong[0] ^= 1;
        assert!(aes_unwrap(&wrong, &wrapped).is_none());
    }

    #[test]
    fn reads_encrypted_and_plain_backups() {
        let tmp = tempfile::tempdir().unwrap();
        let files: &[(&str, &str, &[u8])] = &[("HomeDomain", "Library/SMS/sms.db", b"hello messages"), ("MediaDomain", "a.jpg", &[1, 2, 3])];
        for password in [None, Some("correct horse")] {
            let dir = tmp.path().join(if password.is_some() { "enc" } else { "plain" });
            testing::make(&dir, password, files);
            let b = Backup::open(&dir, password, tmp.path()).unwrap();
            assert_eq!(b.encrypted(), password.is_some());
            assert_eq!(b.read("HomeDomain", "Library/SMS/sms.db").unwrap().unwrap(), b"hello messages");
            assert_eq!(b.read("MediaDomain", "a.jpg").unwrap().unwrap(), vec![1, 2, 3]);
            assert!(b.read("HomeDomain", "nothing").unwrap().is_none());
        }
        let enc = tmp.path().join("enc");
        assert!(matches!(Backup::open(&enc, Some("wrong"), tmp.path()), Err(BackupError::WrongPassword)));
        assert!(matches!(Backup::open(&enc, None, tmp.path()), Err(BackupError::NeedsPassword)));
    }
}
