-- Which notifications billing sends for a workspace (off = never sent). All on by default, as the reminders were before.
ALTER TABLE billing_workspace_settings
    ADD COLUMN notify_due        boolean NOT NULL DEFAULT true,
    ADD COLUMN notify_assignment boolean NOT NULL DEFAULT true,
    ADD COLUMN notify_review     boolean NOT NULL DEFAULT true;
