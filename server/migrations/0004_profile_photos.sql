-- Profile pictures: small JPEGs (at most 256 pixels square), made smaller on the phone or computer they were
-- chosen on. owner is the parent or child the picture belongs to, or a child asked for while their parent decides.
CREATE TABLE IF NOT EXISTS photos (
  id TEXT PRIMARY KEY,
  owner TEXT NOT NULL,
  data TEXT NOT NULL,              -- base64 JPEG
  created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS photos_by_owner ON photos(owner);
ALTER TABLE parents ADD COLUMN photo TEXT;
ALTER TABLE children ADD COLUMN photo TEXT;
