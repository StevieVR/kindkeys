-- When a parent agreed to the Terms of Service and Privacy Policy (when they made their account).
ALTER TABLE parents ADD COLUMN terms_at INTEGER;
-- The secret in the Unsubscribe link at the foot of a parent's emails, so it works without signing in.
ALTER TABLE parents ADD COLUMN mail_key TEXT;
