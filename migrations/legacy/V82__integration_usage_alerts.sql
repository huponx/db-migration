-- Monthly consumption alerts: one row per (connection, month, threshold) that was notified. The primary key is the dedup:
-- the insert that wins is the one that notifies the owner, a second worker or the next sync finds the row and says nothing.
CREATE TABLE integration_usage_alerts (
    connection_id uuid        NOT NULL REFERENCES integration_connections (id) ON DELETE CASCADE,
    month         text        NOT NULL CHECK (month ~ '^\d{4}-\d{2}$'),
    threshold_kwh numeric     NOT NULL,
    total_kwh     numeric     NOT NULL,
    notified_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (connection_id, month, threshold_kwh)
);
