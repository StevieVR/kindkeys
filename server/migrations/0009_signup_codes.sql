-- A new account: a 6-digit code emailed to the parent, to show the email is theirs, before the account is made.
-- Only a hash is kept, it runs out after 15 minutes, and five wrong tries use it up. One per email: asking again
-- replaces the old one. Nothing else about the account is kept until it's made.
CREATE TABLE IF NOT EXISTS signup_codes (
  email TEXT PRIMARY KEY,
  code_hash TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  tries INTEGER NOT NULL DEFAULT 0
);
