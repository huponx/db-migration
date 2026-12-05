-- Finance notifications: a switch per kind of notification of the workspace (off = never sent) and the log that keeps an
-- alert from being sent twice (across replicas and restarts).
ALTER TABLE finance_settings
    ADD COLUMN notify_budget          boolean NOT NULL DEFAULT true,
    ADD COLUMN notify_debt_due        boolean NOT NULL DEFAULT true,
    ADD COLUMN notify_account_access  boolean NOT NULL DEFAULT true,
    -- noisy: opt-in
    ADD COLUMN notify_member_activity boolean NOT NULL DEFAULT false;

-- One row per alert sent: the inserter of the row is the one that sends. Purged after 90 days.
CREATE TABLE finance_notification_log (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    key          text        NOT NULL,
    period       text        NOT NULL,
    sent_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (workspace_id, key, period)
);
CREATE INDEX finance_notification_log_sent_idx ON finance_notification_log (sent_at);
