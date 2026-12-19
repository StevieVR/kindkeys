-- A parent's passcode for opening ReThink on their phones, kept so it carries over to every phone they sign in on:
-- only a slow salted hash of it, keyed with a secret that isn't in the database (PASSCODE_PEPPER), and which version
-- it is (0: none yet), so a phone knows when it was changed on another.
ALTER TABLE parents ADD COLUMN passcode_hash TEXT;
ALTER TABLE parents ADD COLUMN passcode_version INTEGER NOT NULL DEFAULT 0;
