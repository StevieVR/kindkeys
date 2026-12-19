-- Children and phones by family: the family page reads them each time, and the apps check every few seconds while
-- a parent has them open whether anything changed (GET /v1/family/pulse). Without these, each look read every row.
CREATE INDEX IF NOT EXISTS children_by_family ON children(family_id);
CREATE INDEX IF NOT EXISTS devices_by_family ON devices(family_id, last_seen);
