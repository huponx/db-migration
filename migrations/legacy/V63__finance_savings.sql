-- Savings goals: a goal holds ALLOCATIONS, claims on money that already sits in real asset accounts. A goal is not an
-- account and an allocation is not a transaction: nothing here touches finance_ledger_entries, balances, flows or budgets.
-- Moving cash to a savings account stays an ordinary transfer. The allocation of a goal on an account is
-- sum(contribution) - sum(withdrawal) of finance_savings_entries (never stored, never negative: checked under lock).
CREATE TABLE finance_savings_goals (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id   uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    name           text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    note           text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    currency       text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    target_minor   bigint      NOT NULL CHECK (target_minor > 0),
    start_date     date        NOT NULL,
    target_date    date,
    -- planned monthly contribution (information and the monthly reminder)
    monthly_minor  bigint CHECK (monthly_minor > 0),
    reminder_day   smallint CHECK (reminder_day BETWEEN 1 AND 28),
    -- who sees the goal: independent of the visibility of the accounts it draws from
    visibility     text        NOT NULL DEFAULT 'private' CHECK (visibility IN ('shared', 'private', 'restricted')),
    owner_user_id  uuid        REFERENCES identity_users (id) ON DELETE SET NULL,
    completed_at   timestamptz,
    archived_at    timestamptz,
    version        bigint      NOT NULL DEFAULT 1,
    created_by     uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at     timestamptz NOT NULL DEFAULT now(),
    updated_at     timestamptz NOT NULL DEFAULT now(),
    CHECK (visibility = 'shared' OR owner_user_id IS NOT NULL OR archived_at IS NOT NULL),
    CHECK (target_date IS NULL OR target_date >= start_date),
    UNIQUE (id, workspace_id)
);
CREATE INDEX finance_savings_goals_workspace_idx ON finance_savings_goals (workspace_id);

CREATE TABLE finance_savings_goal_access (
    goal_id    uuid NOT NULL REFERENCES finance_savings_goals (id) ON DELETE CASCADE,
    user_id    uuid NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    level      text NOT NULL CHECK (level IN ('view', 'write')),
    granted_by uuid REFERENCES identity_users (id) ON DELETE SET NULL,
    PRIMARY KEY (goal_id, user_id)
);

-- Immutable log, like the ledger: a correction is an opposite entry.
CREATE TABLE finance_savings_entries (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    goal_id      uuid        NOT NULL,
    account_id   uuid        NOT NULL,
    kind         text        NOT NULL CHECK (kind IN ('contribution', 'withdrawal')),
    amount_minor bigint      NOT NULL CHECK (amount_minor > 0),
    currency     text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    occurred_on  date        NOT NULL,
    note         text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    created_by   uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (goal_id, workspace_id) REFERENCES finance_savings_goals (id, workspace_id) ON DELETE CASCADE,
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id)
);
CREATE INDEX finance_savings_entries_goal_idx ON finance_savings_entries (goal_id, occurred_on DESC);
CREATE INDEX finance_savings_entries_account_idx ON finance_savings_entries (account_id);

CREATE FUNCTION finance_savings_entries_immutable() RETURNS trigger AS $$
BEGIN
    -- a DELETE is allowed for the cascade of deleting a whole workspace
    IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'savings entries are immutable (%)', TG_OP USING ERRCODE = '23514';
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER finance_savings_entries_immutable BEFORE UPDATE OR DELETE ON finance_savings_entries
    FOR EACH ROW EXECUTE FUNCTION finance_savings_entries_immutable();

ALTER TABLE finance_settings ADD COLUMN notify_savings boolean NOT NULL DEFAULT true;
