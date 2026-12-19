-- Until when the extra time a parent last gave runs (ms), so it also works through downtime and routines.
ALTER TABLE children ADD COLUMN bonus_until INTEGER NOT NULL DEFAULT 0;
