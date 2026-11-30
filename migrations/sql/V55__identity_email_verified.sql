-- The e-mail of an account is verified when its owner proved they read that mailbox: they opened a link sent to it
-- (the welcome link or a password reset) and set a password with it. An account made by an administrator or by the
-- setup Job, or one whose password was set by somebody else, is not verified until then. Apps that bind something to
-- an e-mail (a workspace invitation) check this column.
ALTER TABLE identity_users ADD COLUMN email_verified_at timestamptz;

-- Accounts that exist already and chose their own password have used the mailbox or were set up by their owner:
-- adopt them, so nobody has to go through a reset. A password somebody else set (must_change_password) does not count.
UPDATE identity_users SET email_verified_at = COALESCE(password_changed_at, created_at)
WHERE password_hash IS NOT NULL AND NOT must_change_password AND NOT pending_approval AND deleted_at IS NULL;
