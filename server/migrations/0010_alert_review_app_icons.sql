-- Bark-style alerts: what an alert is about (bullying, sexual content...), whether a parent has opened it, saved
-- it, and said whether its advice helped.
ALTER TABLE alerts ADD COLUMN category TEXT;
ALTER TABLE alerts ADD COLUMN seen_at INTEGER;
ALTER TABLE alerts ADD COLUMN saved INTEGER NOT NULL DEFAULT 0;
ALTER TABLE alerts ADD COLUMN helpful INTEGER;            -- 1 yes, 0 no, empty not answered

-- An app that's gone from the phone (uninstalled, or just being updated, when Android briefly stops listing it)
-- is remembered, so coming back doesn't make it a new app that needs a parent's OK all over again.
ALTER TABLE apps ADD COLUMN removed_at INTEGER;

-- The icons of the apps on a family's phones (small PNGs from the child's phone), shown beside alerts and in
-- screen time. Kept per family, so one family's phone can never change what another family sees.
CREATE TABLE IF NOT EXISTS app_icons (
  family_id TEXT NOT NULL REFERENCES families(id) ON DELETE CASCADE,
  package TEXT NOT NULL,
  data TEXT NOT NULL,                                     -- base64 PNG
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (family_id, package)
);
