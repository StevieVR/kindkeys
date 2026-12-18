-- A parent's emails: one for each worrying alert, and a summary of the week on Sundays. Both off until they turn them on.
ALTER TABLE parents ADD COLUMN email_alerts INTEGER NOT NULL DEFAULT 0;
ALTER TABLE parents ADD COLUMN weekly_email INTEGER NOT NULL DEFAULT 0;
-- How many alert emails went to a parent on mail_day, so a bad day can't send hundreds.
ALTER TABLE parents ADD COLUMN mail_day TEXT;
ALTER TABLE parents ADD COLUMN mail_count INTEGER NOT NULL DEFAULT 0;
-- When the last weekly email went, so it goes once a week even if the daily job runs twice.
ALTER TABLE parents ADD COLUMN weekly_sent_at INTEGER;

-- What a child's phone did, for the parent's history and timeline: websites opened, videos watched, searches made.
CREATE TABLE IF NOT EXISTS activity (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  child_id TEXT NOT NULL REFERENCES children(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,      -- site, video or search
  at INTEGER NOT NULL,
  title TEXT NOT NULL,     -- the website (its address), the video's name, or the words searched
  detail TEXT,             -- the page's title, the video's channel
  app_name TEXT,
  app_package TEXT,
  client_id TEXT,
  UNIQUE (device_id, client_id)
);
CREATE INDEX IF NOT EXISTS activity_child_at ON activity (child_id, at);
