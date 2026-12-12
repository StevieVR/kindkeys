-- Waking a child's Android phone the moment a parent changes something: Firebase's address for this copy of the
-- app (it says only "check in now"). Empty until the phone sends one.
ALTER TABLE devices ADD COLUMN push_token TEXT;

-- The live map: until when a parent is looking, so the phone sends where it is every 15 seconds.
ALTER TABLE devices ADD COLUMN live_until INTEGER NOT NULL DEFAULT 0;

-- When a phone was last woken for the live map: a phone deep asleep sends one location per wake-up, so while
-- a parent watches and its location is stale, it's woken again, but not more than every 30 seconds.
ALTER TABLE devices ADD COLUMN live_woke INTEGER NOT NULL DEFAULT 0;
