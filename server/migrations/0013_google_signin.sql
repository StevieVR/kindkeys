-- Sign in with Google: which Google account is a parent's, and sign-ins on their way through Google.
ALTER TABLE parents ADD COLUMN google_sub TEXT;
-- 0 for an account made with Google until a password is set (Forgot Password), so asking for it again says how.
ALTER TABLE parents ADD COLUMN password_set INTEGER NOT NULL DEFAULT 1;
CREATE UNIQUE INDEX parents_google_sub ON parents (google_sub) WHERE google_sub IS NOT NULL;
CREATE TABLE google_signins (
  state TEXT PRIMARY KEY,       -- sent to Google and back
  app TEXT NOT NULL,            -- where the parent goes back to: web, android, ios or desktop
  port INTEGER,                 -- the computer app's one-time address on the computer itself
  client_state TEXT NOT NULL,   -- the app's own check that the answer is for the sign-in it started
  challenge TEXT NOT NULL,      -- the hash of a secret only that app knows, which it shows to finish
  terms INTEGER NOT NULL DEFAULT 0,
  code_hash TEXT,               -- the one-time code handed back, once Google has said who it is
  parent_id TEXT,
  created_at INTEGER NOT NULL
);
CREATE INDEX google_signins_code ON google_signins (code_hash);
