-- Where an alert came from, and where the phone was for an SOS.
ALTER TABLE alerts ADD COLUMN kind TEXT;   -- sent (or empty) | incoming | search | place | sos
ALTER TABLE alerts ADD COLUMN lat REAL;
ALTER TABLE alerts ADD COLUMN lon REAL;
