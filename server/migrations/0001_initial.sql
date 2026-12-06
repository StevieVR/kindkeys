-- ReThink server database (Cloudflare D1 in production, SQLite on a test machine).
-- Times are milliseconds since 1970 (UTC). Deleting a family deletes everything in it.

CREATE TABLE IF NOT EXISTS parents (
  id TEXT PRIMARY KEY,
  email TEXT NOT NULL UNIQUE COLLATE NOCASE,
  name TEXT NOT NULL,
  password TEXT NOT NULL,          -- pbkdf2$iterations$salt$hash
  recovery TEXT NOT NULL,          -- hash of the one-time recovery key shown at sign-up
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS sessions (
  token_hash TEXT PRIMARY KEY,
  parent_id TEXT NOT NULL REFERENCES parents(id) ON DELETE CASCADE,
  label TEXT,
  created_at INTEGER NOT NULL,
  last_used INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS families (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS members (
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  parent_id TEXT NOT NULL UNIQUE REFERENCES parents(id) ON DELETE CASCADE,
  role TEXT NOT NULL,              -- organiser | parent
  PRIMARY KEY (family_id, parent_id)
);

CREATE TABLE IF NOT EXISTS invites (
  code TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  expires_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS children (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  birth_year INTEGER,
  color TEXT NOT NULL,
  policy TEXT NOT NULL,            -- JSON, see policy.ts
  policy_version INTEGER NOT NULL DEFAULT 1,
  bonus_day TEXT,                  -- the child's local day the bonus minutes are for (YYYY-MM-DD)
  bonus_minutes INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS devices (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  child_id TEXT NOT NULL REFERENCES children(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  platform TEXT NOT NULL,          -- ios | android
  model TEXT,
  os_version TEXT,
  app_version TEXT,
  timezone TEXT,
  status TEXT,                     -- JSON: battery, keyboard on, permissions...
  locked INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  last_seen INTEGER NOT NULL
);

-- A parent's offer to link a phone to a child: a 6-digit code or a QR code, then the parent approves.
CREATE TABLE IF NOT EXISTS links (
  id TEXT PRIMARY KEY,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  child_id TEXT NOT NULL REFERENCES children(id) ON DELETE CASCADE,
  code TEXT NOT NULL,
  secret_hash TEXT NOT NULL,
  status TEXT NOT NULL,            -- waiting | claimed | approved | denied
  claim_hash TEXT,
  device_name TEXT,
  platform TEXT,
  model TEXT,
  os_version TEXT,
  device_id TEXT,
  device_token TEXT,               -- handed to the phone once, then cleared
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS links_by_code ON links(code);

CREATE TABLE IF NOT EXISTS alerts (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  child_id TEXT,
  device_id TEXT,
  client_id TEXT,
  level TEXT NOT NULL,             -- alert | wellbeing | warn | info
  score REAL,
  reason TEXT,
  message TEXT NOT NULL,
  app_name TEXT,
  app_package TEXT,
  recipient TEXT,
  occurred_at INTEGER,
  received_at INTEGER NOT NULL,
  UNIQUE (device_id, client_id)
);
CREATE INDEX IF NOT EXISTS alerts_by_family ON alerts(family_id, id);

-- Things a child asks for: more time, a new or blocked app, a blocked website.
CREATE TABLE IF NOT EXISTS requests (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  child_id TEXT NOT NULL REFERENCES children(id) ON DELETE CASCADE,
  device_id TEXT,
  kind TEXT NOT NULL,              -- time | app | site
  detail TEXT NOT NULL,            -- JSON
  note TEXT,
  status TEXT NOT NULL,            -- pending | approved | denied
  created_at INTEGER NOT NULL,
  decided_at INTEGER,
  decided_by TEXT
);
CREATE INDEX IF NOT EXISTS requests_by_family ON requests(family_id, status);

CREATE TABLE IF NOT EXISTS usage (
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  day TEXT NOT NULL,               -- the child's local day, YYYY-MM-DD
  package TEXT NOT NULL,
  name TEXT,
  minutes INTEGER NOT NULL,
  opens INTEGER,
  PRIMARY KEY (device_id, day, package)
);

CREATE TABLE IF NOT EXISTS apps (
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  package TEXT NOT NULL,
  name TEXT NOT NULL,
  category TEXT,
  first_seen INTEGER NOT NULL,
  PRIMARY KEY (device_id, package)
);

CREATE TABLE IF NOT EXISTS locations (
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  at INTEGER NOT NULL,
  lat REAL NOT NULL,
  lon REAL NOT NULL,
  accuracy REAL,
  PRIMARY KEY (device_id, at)
);

-- One-off instructions for a phone, such as "play a sound".
CREATE TABLE IF NOT EXISTS commands (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  done_at INTEGER
);

-- Recent failed sign-ins and link codes, to slow down guessing.
CREATE TABLE IF NOT EXISTS attempts (
  key TEXT NOT NULL,
  at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS attempts_by_key ON attempts(key, at);
