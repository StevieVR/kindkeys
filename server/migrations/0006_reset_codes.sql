-- A forgotten password: a 6-digit code emailed to the parent. Only a hash is kept, it runs out after 15 minutes,
-- and five wrong tries use it up. One per parent: asking again replaces the old one.
CREATE TABLE IF NOT EXISTS reset_codes (
  parent_id TEXT PRIMARY KEY REFERENCES parents(id) ON DELETE CASCADE,
  code_hash TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  tries INTEGER NOT NULL DEFAULT 0
);

-- The recovery keys that came before are no longer used: their hashes go.
UPDATE parents SET recovery = '';
