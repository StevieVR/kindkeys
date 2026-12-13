-- A parent's phone: Firebase's address for this copy of the app, so an SOS or a worrying alert reaches it in
-- seconds (the message says only "check alerts now"). Kept with the sign-in, so signing out forgets it.
ALTER TABLE sessions ADD COLUMN push_token TEXT;
