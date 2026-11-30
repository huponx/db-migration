-- Planned transactions: an income, expense or transfer dated after today (of the workspace) is stored as 'planned' with
-- no ledger entries, so it changes no balance, flow or budget until it is completed. status is its own column: balances
-- never depend on comparing dates. Rows that exist stay 'posted' (no backfill).
ALTER TABLE finance_transactions
    ADD COLUMN status              text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'planned')),
    ADD COLUMN completed_at        timestamptz,
    -- what the due-notification job has sent (it never posts anything)
    ADD COLUMN due_notified_at     timestamptz,
    ADD COLUMN overdue_notified_at timestamptz,
    ADD CONSTRAINT finance_transactions_planned_type CHECK (status <> 'planned' OR type IN ('income', 'expense', 'transfer'));

-- the dashboard list and the job
CREATE INDEX finance_transactions_planned_idx ON finance_transactions (occurred_on, id) WHERE status = 'planned' AND voided_at IS NULL;

-- the workspace time zone decides what "today" is; the old global default stays the default
ALTER TABLE finance_settings
    ADD COLUMN timezone            text    NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
    ADD COLUMN notify_planned_due  boolean NOT NULL DEFAULT true;
