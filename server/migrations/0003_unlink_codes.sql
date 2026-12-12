-- A code a parent makes so their child's phone can be unlinked on the phone itself. Only a hash is kept,
-- and it runs out after 10 minutes. One per child: making a new one replaces the old.
CREATE TABLE IF NOT EXISTS unlink_codes (
  child_id TEXT PRIMARY KEY REFERENCES children(id) ON DELETE CASCADE,
  code_hash TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
