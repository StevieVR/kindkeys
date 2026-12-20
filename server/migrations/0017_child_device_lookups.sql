-- A child's phones, alerts and requests, a phone's commands and requests, a parent's sign-ins and a link being
-- claimed: the phones look several of these up each time they check in, and a child's page and timeline read the
-- rest. Without these, each look read every family's rows, so it got slower (and used more of the free allowance)
-- with every family that joined.
CREATE INDEX IF NOT EXISTS devices_by_child ON devices(child_id);
CREATE INDEX IF NOT EXISTS alerts_by_child ON alerts(child_id, received_at);
CREATE INDEX IF NOT EXISTS requests_by_child ON requests(child_id, status);
CREATE INDEX IF NOT EXISTS requests_by_device ON requests(device_id, created_at);
CREATE INDEX IF NOT EXISTS commands_by_device ON commands(device_id, done_at);
CREATE INDEX IF NOT EXISTS sessions_by_parent ON sessions(parent_id);
CREATE INDEX IF NOT EXISTS links_by_secret ON links(secret_hash);
