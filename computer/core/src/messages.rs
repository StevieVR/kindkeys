//! Messages from an iPhone backup: Messages (iMessage and SMS) and WhatsApp, sent and received, with who they were with.

use std::collections::HashMap;
use std::path::Path;

use rusqlite::{Connection, OpenFlags};

use crate::backup::{Backup, BackupError};

/// Seconds between 1970 and 2001, where Apple's clock starts.
const APPLE_EPOCH: i64 = 978_307_200;

#[derive(Clone, Debug, PartialEq)]
pub struct Attachment {
    pub domain: String,
    pub path: String,
    pub mime: Option<String>,
}

impl Attachment {
    /// A picture the photo check can read (HEIC isn't: decoding it needs a library under the LGPL).
    pub fn is_checkable_picture(&self) -> bool {
        let p = self.path.to_ascii_lowercase();
        let by_mime = matches!(self.mime.as_deref(), Some("image/jpeg") | Some("image/png") | Some("image/heic") | Some("image/heif"));
        by_mime || [".jpg", ".jpeg", ".png", ".heic", ".heif"].iter().any(|e| p.ends_with(e))
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Message {
    /// Stable across checks, so a message is only reported once.
    pub id: String,
    pub app_name: &'static str,
    pub app_package: &'static str,
    pub from_me: bool,
    pub text: String,
    /// Unix seconds.
    pub at: i64,
    /// Who it was with: a contact's name if the iPhone has one, or their number, or the group's name.
    pub chat: String,
    pub group: bool,
    /// Who sent a received group message.
    pub sender: Option<String>,
    pub attachments: Vec<Attachment>,
}

impl Message {
    /// Who a sent message went to, or where a received one came from, as the parent sees it.
    pub fn recipient(&self) -> String {
        if self.group {
            match self.sender.as_deref().filter(|_| !self.from_me) {
                Some(s) => format!("{s} in {} (group)", self.chat),
                None => format!("{} (group)", self.chat),
            }
        } else {
            self.chat.clone()
        }
    }
}

/// Apple's date: nanoseconds since 2001 on iOS 11 and later, seconds before.
fn apple_time(v: i64) -> i64 {
    if v.abs() > 10_000_000_000 {
        v / 1_000_000_000 + APPLE_EPOCH
    } else {
        v + APPLE_EPOCH
    }
}

/// Since iOS 16 a message's words can be only in attributedBody (an NSAttributedString in Apple's "typedstream").
pub fn attributed_text(blob: &[u8]) -> Option<String> {
    let at = blob.windows(8).position(|w| w == b"NSString")? + 8;
    let rest = blob.get(at..)?;
    // A few bytes of class information, then '+' and the length.
    let plus = rest.iter().take(12).position(|&b| b == b'+')? + 1;
    let rest = rest.get(plus..)?;
    let (len, start) = match *rest.first()? {
        0x81 => (u16::from_le_bytes([*rest.get(1)?, *rest.get(2)?]) as usize, 3),
        0x82 => (u32::from_le_bytes([*rest.get(1)?, *rest.get(2)?, *rest.get(3)?, *rest.get(4)?]) as usize, 5),
        n => (n as usize, 1),
    };
    let bytes = rest.get(start..start + len)?;
    Some(String::from_utf8_lossy(bytes).to_string())
}

/// The child's contacts, to show names instead of numbers.
#[derive(Default)]
pub struct Contacts {
    names: HashMap<String, String>,
}

impl Contacts {
    pub fn read(backup: &Backup, work: &Path) -> Contacts {
        let db = work.join("contacts.db");
        let mut out = Contacts::default();
        if !matches!(backup.extract("HomeDomain", "Library/AddressBook/AddressBook.sqlitedb", &db), Ok(true)) {
            return out;
        }
        if let Ok(conn) = Connection::open_with_flags(&db, OpenFlags::SQLITE_OPEN_READ_ONLY) {
            let rows = conn.prepare(
                "SELECT p.First, p.Last, p.Organization, v.value FROM ABPerson p JOIN ABMultiValue v ON v.record_id = p.ROWID
                 WHERE v.property IN (3, 4) AND v.value IS NOT NULL",
            );
            if let Ok(mut st) = rows {
                let it = st.query_map([], |r| {
                    Ok((r.get::<_, Option<String>>(0)?, r.get::<_, Option<String>>(1)?, r.get::<_, Option<String>>(2)?, r.get::<_, String>(3)?))
                });
                if let Ok(it) = it {
                    for (first, last, org, value) in it.flatten() {
                        let name = [first, last].into_iter().flatten().collect::<Vec<_>>().join(" ");
                        let name = if name.trim().is_empty() { org.unwrap_or_default() } else { name };
                        if !name.trim().is_empty() {
                            out.names.insert(contact_key(&value), name.trim().to_string());
                        }
                    }
                }
            }
        }
        let _ = std::fs::remove_file(db);
        out
    }

    /// A name for a number or email, or the number itself.
    pub fn name(&self, handle: &str) -> String {
        self.names.get(&contact_key(handle)).cloned().unwrap_or_else(|| handle.to_string())
    }

    #[cfg(test)]
    pub fn with(pairs: &[(&str, &str)]) -> Contacts {
        Contacts { names: pairs.iter().map(|(h, n)| (contact_key(h), n.to_string())).collect() }
    }
}

/// Numbers match on their last 9 digits ("+44 7700 900123" is "07700 900123"); emails as written, in lower case.
fn contact_key(handle: &str) -> String {
    if handle.contains('@') {
        return handle.trim().to_lowercase();
    }
    let digits: String = handle.chars().filter(|c| c.is_ascii_digit()).collect();
    let n = digits.len();
    if n > 9 {
        digits[n - 9..].to_string()
    } else {
        digits
    }
}

/// Messages (iMessage and SMS) at or after [since] (Unix seconds), oldest first.
pub fn imessages(backup: &Backup, work: &Path, contacts: &Contacts, since: i64) -> Result<Vec<Message>, BackupError> {
    let db = work.join("sms.db");
    if !backup.extract("HomeDomain", "Library/SMS/sms.db", &db)? {
        return Ok(vec![]);
    }
    let out = read_sms_db(&db, contacts, since);
    let _ = std::fs::remove_file(&db);
    Ok(out?)
}

pub fn read_sms_db(db: &Path, contacts: &Contacts, since: i64) -> rusqlite::Result<Vec<Message>> {
    let conn = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    let since_apple = (since - APPLE_EPOCH).max(0);
    // Newer iPhones store nanoseconds: compare in both units.
    let mut st = conn.prepare(
        "SELECT m.ROWID, m.guid, m.text, m.attributedBody, m.date, m.is_from_me, h.id,
                c.display_name, c.chat_identifier, c.style, m.service
         FROM message m
         LEFT JOIN handle h ON h.ROWID = m.handle_id
         LEFT JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
         LEFT JOIN chat c ON c.ROWID = cmj.chat_id
         WHERE (m.date >= ?1 * 1000000000 OR (m.date < 10000000000 AND m.date >= ?1))
           AND COALESCE(m.associated_message_type, 0) = 0
         ORDER BY m.date",
    )?;
    let rows = st.query_map([since_apple], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            r.get::<_, Option<String>>(1)?,
            r.get::<_, Option<String>>(2)?,
            r.get::<_, Option<Vec<u8>>>(3)?,
            r.get::<_, Option<i64>>(4)?,
            r.get::<_, Option<i64>>(5)?,
            r.get::<_, Option<String>>(6)?,
            r.get::<_, Option<String>>(7)?,
            r.get::<_, Option<String>>(8)?,
            r.get::<_, Option<i64>>(9)?,
            r.get::<_, Option<String>>(10)?,
        ))
    })?;
    let mut att = conn.prepare(
        "SELECT a.filename, a.mime_type FROM message_attachment_join j JOIN attachment a ON a.ROWID = j.attachment_id WHERE j.message_id = ?1",
    )?;
    let mut out = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for row in rows {
        let (rowid, guid, text, body, date, from_me, handle, display, chat_id, style, service) = row?;
        if !seen.insert(rowid) {
            continue; // a message in two chats (rare): once is enough
        }
        let text = text.filter(|t| !t.trim().is_empty()).or_else(|| body.as_deref().and_then(attributed_text)).unwrap_or_default();
        // U+FFFC stands where an attachment goes.
        let text = text.replace('\u{FFFC}', "").trim().to_string();
        let group = style == Some(43);
        let chat = if group {
            display.filter(|d| !d.trim().is_empty()).unwrap_or_else(|| "a group chat".to_string())
        } else {
            contacts.name(handle.as_deref().or(chat_id.as_deref()).unwrap_or("someone"))
        };
        let mut attachments = Vec::new();
        for a in att.query_map([rowid], |r| Ok((r.get::<_, Option<String>>(0)?, r.get::<_, Option<String>>(1)?)))? {
            let (file, mime) = a?;
            if let Some(file) = file {
                // "~/Library/SMS/Attachments/..." is "Library/SMS/Attachments/..." in MediaDomain.
                let path = file.trim_start_matches("~/").trim_start_matches("/var/mobile/").to_string();
                attachments.push(Attachment { domain: "MediaDomain".into(), path, mime });
            }
        }
        if text.is_empty() && attachments.is_empty() {
            continue;
        }
        let sms = service.as_deref() == Some("SMS");
        let sender = if group && from_me != Some(1) { handle.as_deref().map(|h| contacts.name(h)) } else { None };
        out.push(Message {
            id: format!("im-{}", guid.unwrap_or_else(|| rowid.to_string())),
            app_name: if sms { "Messages (SMS)" } else { "Messages" },
            app_package: "com.apple.MobileSMS",
            from_me: from_me == Some(1),
            text,
            at: apple_time(date.unwrap_or(0)),
            chat,
            group,
            sender,
            attachments,
        });
    }
    Ok(out)
}

const WHATSAPP: &str = "AppDomainGroup-group.net.whatsapp.WhatsApp.shared";

/// WhatsApp messages at or after [since] (Unix seconds), oldest first.
pub fn whatsapp(backup: &Backup, work: &Path, contacts: &Contacts, since: i64) -> Result<Vec<Message>, BackupError> {
    let db = work.join("whatsapp.db");
    if !backup.extract(WHATSAPP, "ChatStorage.sqlite", &db)? {
        return Ok(vec![]);
    }
    let out = read_whatsapp_db(&db, contacts, since);
    let _ = std::fs::remove_file(&db);
    Ok(out?)
}

pub fn read_whatsapp_db(db: &Path, contacts: &Contacts, since: i64) -> rusqlite::Result<Vec<Message>> {
    let conn = Connection::open_with_flags(db, OpenFlags::SQLITE_OPEN_READ_ONLY)?;
    // Who sent a group message is in ZWAGROUPMEMBER; if a WhatsApp version lays that out differently, go without.
    let with_members = "SELECT m.Z_PK, m.ZSTANZAID, m.ZTEXT, m.ZMESSAGEDATE, m.ZISFROMME, s.ZPARTNERNAME, s.ZCONTACTJID, s.ZSESSIONTYPE,
                i.ZMEDIALOCALPATH, m.ZMESSAGETYPE, g.ZCONTACTNAME, g.ZMEMBERJID
         FROM ZWAMESSAGE m
         LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
         LEFT JOIN ZWAMEDIAITEM i ON i.Z_PK = m.ZMEDIAITEM
         LEFT JOIN ZWAGROUPMEMBER g ON g.Z_PK = m.ZGROUPMEMBER
         WHERE m.ZMESSAGEDATE >= ?1
         ORDER BY m.ZMESSAGEDATE";
    let mut st = match conn.prepare(with_members) {
        Ok(st) => st,
        Err(_) => conn.prepare(
            "SELECT m.Z_PK, m.ZSTANZAID, m.ZTEXT, m.ZMESSAGEDATE, m.ZISFROMME, s.ZPARTNERNAME, s.ZCONTACTJID, s.ZSESSIONTYPE,
                    i.ZMEDIALOCALPATH, m.ZMESSAGETYPE, NULL, NULL
             FROM ZWAMESSAGE m
             LEFT JOIN ZWACHATSESSION s ON s.Z_PK = m.ZCHATSESSION
             LEFT JOIN ZWAMEDIAITEM i ON i.Z_PK = m.ZMEDIAITEM
             WHERE m.ZMESSAGEDATE >= ?1
             ORDER BY m.ZMESSAGEDATE",
        )?,
    };
    let rows = st.query_map([(since - APPLE_EPOCH) as f64], |r| {
        Ok((
            r.get::<_, i64>(0)?,
            r.get::<_, Option<String>>(1)?,
            r.get::<_, Option<String>>(2)?,
            r.get::<_, Option<f64>>(3)?,
            r.get::<_, Option<i64>>(4)?,
            r.get::<_, Option<String>>(5)?,
            r.get::<_, Option<String>>(6)?,
            r.get::<_, Option<i64>>(7)?,
            r.get::<_, Option<String>>(8)?,
            r.get::<_, Option<i64>>(9)?,
            r.get::<_, Option<String>>(10)?,
            r.get::<_, Option<String>>(11)?,
        ))
    })?;
    let mut out = Vec::new();
    for row in rows {
        let (pk, stanza, text, date, from_me, partner, jid, session_type, media, kind, member_name, member_jid) = row?;
        // Type 0 is text, 1 a picture; the rest (calls, system notes, stickers) are left alone.
        if !matches!(kind, Some(0) | Some(1) | None) {
            continue;
        }
        let text = text.unwrap_or_default().trim().to_string();
        let mut attachments = Vec::new();
        if kind == Some(1) {
            if let Some(m) = media.filter(|m| !m.is_empty()) {
                attachments.push(Attachment { domain: WHATSAPP.into(), path: format!("Message/{}", m.trim_start_matches('/')), mime: None });
            }
        }
        if text.is_empty() && attachments.is_empty() {
            continue;
        }
        let group = session_type == Some(1) || jid.as_deref().is_some_and(|j| j.ends_with("@g.us"));
        let number = jid.as_deref().and_then(|j| j.split('@').next()).map(|n| format!("+{n}"));
        let chat = match (group, partner.filter(|p| !p.trim().is_empty())) {
            (true, Some(p)) => p,
            (true, None) => "a group chat".to_string(),
            (false, p) => match number.as_deref().map(|n| contacts.name(n)) {
                Some(named) if Some(&named) != number.as_ref() => named,
                _ => p.or(number).unwrap_or_else(|| "someone".to_string()),
            },
        };
        let sender = if group && from_me != Some(1) {
            let number = member_jid.as_deref().and_then(|j| j.split('@').next()).map(|n| format!("+{n}"));
            match number.as_deref().map(|n| contacts.name(n)) {
                Some(named) if Some(&named) != number.as_ref() => Some(named),
                _ => member_name.filter(|n| !n.trim().is_empty()).or(number),
            }
        } else {
            None
        };
        out.push(Message {
            id: format!("wa-{}", stanza.unwrap_or_else(|| pk.to_string())),
            app_name: "WhatsApp",
            app_package: "net.whatsapp.WhatsApp",
            from_me: from_me == Some(1),
            text,
            at: date.map(|d| d as i64 + APPLE_EPOCH).unwrap_or(0),
            chat,
            group,
            sender,
            attachments,
        });
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sms_db(path: &Path) {
        let c = Connection::open(path).unwrap();
        c.execute_batch(
            "CREATE TABLE message (ROWID INTEGER PRIMARY KEY, guid TEXT, text TEXT, attributedBody BLOB, handle_id INTEGER,
                date INTEGER, is_from_me INTEGER, service TEXT, associated_message_type INTEGER DEFAULT 0);
             CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);
             CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, chat_identifier TEXT, display_name TEXT, style INTEGER);
             CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
             CREATE TABLE attachment (ROWID INTEGER PRIMARY KEY, filename TEXT, mime_type TEXT);
             CREATE TABLE message_attachment_join (message_id INTEGER, attachment_id INTEGER);
             INSERT INTO handle VALUES (1, '+447700900123'), (2, 'friend@example.com');
             INSERT INTO chat VALUES (1, '+447700900123', '', 45), (2, 'chat1234', 'Year 8', 43);",
        )
        .unwrap();
        let ns = |unix: i64| (unix - APPLE_EPOCH) * 1_000_000_000;
        // An old one, a sent one, one only in attributedBody, a reaction, a picture in a group.
        let mut body = b"\x04\x0bstreamtyped\x81\xe8\x03\x84\x01@\x84\x84\x84\x12NSAttributedString\x00\x84\x84\x08NSObject\x00\x85\x92\x84\x84\x84\x08NSString\x01\x94\x84\x01+".to_vec();
        body.push(14);
        body.extend_from_slice(b"you're so dumb");
        body.extend_from_slice(b"\x86\x84\x02iI\x01\x0e");
        c.execute("INSERT INTO message VALUES (1, 'g1', 'old', NULL, 1, ?1, 0, 'iMessage', 0)", [ns(1_000_000_000)]).unwrap();
        c.execute("INSERT INTO message VALUES (2, 'g2', 'kys loser', NULL, 1, ?1, 1, 'iMessage', 0)", [ns(1_800_000_000)]).unwrap();
        c.execute("INSERT INTO message VALUES (3, 'g3', NULL, ?1, 1, ?2, 0, 'SMS', 0)", rusqlite::params![body, ns(1_800_000_100)]).unwrap();
        c.execute("INSERT INTO message VALUES (4, 'g4', 'Loved “kys loser”', NULL, 1, ?1, 0, 'iMessage', 2000)", [ns(1_800_000_200)]).unwrap();
        c.execute("INSERT INTO message VALUES (5, 'g5', '\u{FFFC}', NULL, 2, ?1, 0, 'iMessage', 0)", [ns(1_800_000_300)]).unwrap();
        c.execute_batch(
            "INSERT INTO chat_message_join VALUES (1,1),(1,2),(1,3),(1,4),(2,5);
             INSERT INTO attachment VALUES (1, '~/Library/SMS/Attachments/ab/11/GUID/IMG_0001.JPG', 'image/jpeg');
             INSERT INTO message_attachment_join VALUES (5, 1);",
        )
        .unwrap();
    }

    #[test]
    fn reads_messages() {
        let tmp = tempfile::tempdir().unwrap();
        let db = tmp.path().join("sms.db");
        sms_db(&db);
        let contacts = Contacts::with(&[("07700 900123", "Jordan")]);
        let m = read_sms_db(&db, &contacts, 1_700_000_000).unwrap();
        assert_eq!(m.len(), 3, "{m:?}");
        assert_eq!((m[0].text.as_str(), m[0].from_me, m[0].chat.as_str(), m[0].at), ("kys loser", true, "Jordan", 1_800_000_000));
        assert_eq!(m[0].id, "im-g2");
        assert_eq!((m[1].text.as_str(), m[1].from_me, m[1].app_name), ("you're so dumb", false, "Messages (SMS)"));
        assert_eq!((m[2].group, m[2].recipient().as_str(), m[2].text.as_str()), (true, "friend@example.com in Year 8 (group)", ""));
        assert_eq!(m[2].attachments[0].path, "Library/SMS/Attachments/ab/11/GUID/IMG_0001.JPG");
        assert!(m[2].attachments[0].is_checkable_picture());
    }

    #[test]
    fn reads_whatsapp() {
        let tmp = tempfile::tempdir().unwrap();
        let db = tmp.path().join("wa.db");
        let c = Connection::open(&db).unwrap();
        c.execute_batch(
            "CREATE TABLE ZWAMESSAGE (Z_PK INTEGER PRIMARY KEY, ZSTANZAID TEXT, ZTEXT TEXT, ZMESSAGEDATE REAL, ZISFROMME INTEGER,
                ZCHATSESSION INTEGER, ZMEDIAITEM INTEGER, ZMESSAGETYPE INTEGER, ZGROUPMEMBER INTEGER);
             CREATE TABLE ZWAGROUPMEMBER (Z_PK INTEGER PRIMARY KEY, ZCONTACTNAME TEXT, ZMEMBERJID TEXT);
             INSERT INTO ZWAGROUPMEMBER VALUES (1, 'Sam', '447700900999@s.whatsapp.net');
             CREATE TABLE ZWACHATSESSION (Z_PK INTEGER PRIMARY KEY, ZPARTNERNAME TEXT, ZCONTACTJID TEXT, ZSESSIONTYPE INTEGER);
             CREATE TABLE ZWAMEDIAITEM (Z_PK INTEGER PRIMARY KEY, ZMEDIALOCALPATH TEXT);
             INSERT INTO ZWACHATSESSION VALUES (1, 'Jo', '447700900123@s.whatsapp.net', 0), (2, 'Football', '1203@g.us', 1);
             INSERT INTO ZWAMEDIAITEM VALUES (1, 'Media/1203@g.us/a/b/photo.jpg');",
        )
        .unwrap();
        let t = (1_800_000_000 - APPLE_EPOCH) as f64;
        c.execute("INSERT INTO ZWAMESSAGE VALUES (1, 'S1', 'send nudes', ?1, 0, 1, NULL, 0, NULL)", [t]).unwrap();
        c.execute("INSERT INTO ZWAMESSAGE VALUES (2, 'S2', NULL, ?1, 1, 2, 1, 1, NULL)", [t + 5.0]).unwrap();
        c.execute("INSERT INTO ZWAMESSAGE VALUES (3, 'S3', NULL, ?1, 1, 2, NULL, 10, NULL)", [t + 9.0]).unwrap();
        c.execute("INSERT INTO ZWAMESSAGE VALUES (4, 'S4', 'ur ugly', ?1, 0, 2, NULL, 0, 1)", [t + 12.0]).unwrap();
        drop(c);
        let m = read_whatsapp_db(&db, &Contacts::with(&[("+44 7700 900123", "Jordan")]), 1_700_000_000).unwrap();
        assert_eq!(m.len(), 3);
        assert_eq!((m[0].chat.as_str(), m[0].from_me, m[0].text.as_str()), ("Jordan", false, "send nudes"));
        assert_eq!(m[1].recipient(), "Football (group)");
        assert_eq!(m[2].recipient(), "Sam in Football (group)");
        assert_eq!(m[1].attachments[0].path, "Message/Media/1203@g.us/a/b/photo.jpg");
    }
}
