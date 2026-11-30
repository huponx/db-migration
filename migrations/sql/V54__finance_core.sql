-- Finance: the money of a workspace. Balances are never stored: finance_ledger_entries is immutable and is the
-- only source of every balance (see finance/README.md). Every table carries workspace_id and is removed with the
-- workspace. Amounts are int64 minor units of the currency of their account.
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- The permissions themselves are registered by the service at its start (identity_permissions is written by the
-- services since V38); the role only has to hold the names.
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('member', 'finance:ledger:read'),
    ('member', 'finance:ledger:write'),
    ('member', 'finance:settings:write')
ON CONFLICT DO NOTHING;

CREATE TABLE finance_settings (
    workspace_id uuid PRIMARY KEY REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    currency     text NOT NULL DEFAULT 'VND' CHECK (currency ~ '^[A-Z]{3}$')
);

CREATE TABLE finance_accounts (
    id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id        uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    name                text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    type                text        NOT NULL CHECK (type IN ('cash', 'bank', 'ewallet', 'savings', 'other', 'credit_card')),
    class               text        NOT NULL CHECK (class IN ('asset', 'liability')),
    currency            text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    credit_limit_minor  bigint CHECK (credit_limit_minor >= 0),
    -- Private by default: sharing an account is an explicit choice.
    visibility          text        NOT NULL DEFAULT 'private' CHECK (visibility IN ('shared', 'private', 'restricted')),
    owner_user_id       uuid        REFERENCES identity_users (id) ON DELETE SET NULL,
    include_in_overview boolean     NOT NULL DEFAULT false,
    archived_at         timestamptz,
    version             bigint      NOT NULL DEFAULT 1,
    created_by          uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at          timestamptz NOT NULL DEFAULT now(),
    CHECK ((type = 'credit_card') = (class = 'liability')),
    CHECK (credit_limit_minor IS NULL OR type = 'credit_card'),
    CHECK (visibility = 'shared' OR owner_user_id IS NOT NULL OR archived_at IS NOT NULL),
    UNIQUE (id, workspace_id)
);
CREATE INDEX finance_accounts_workspace_idx ON finance_accounts (workspace_id);

CREATE TABLE finance_account_access (
    account_id uuid NOT NULL REFERENCES finance_accounts (id) ON DELETE CASCADE,
    user_id    uuid NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    level      text NOT NULL CHECK (level IN ('view', 'write')),
    granted_by uuid REFERENCES identity_users (id) ON DELETE SET NULL,
    PRIMARY KEY (account_id, user_id)
);

CREATE TABLE finance_categories (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    kind         text        NOT NULL CHECK (kind IN ('income', 'expense')),
    name         text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    icon         text        NOT NULL DEFAULT '',
    colour       text        NOT NULL DEFAULT '',
    archived_at  timestamptz,
    version      bigint      NOT NULL DEFAULT 1,
    created_at   timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id, workspace_id, kind)
);
-- Archived ones included, so a name is never reused while the history still shows it.
CREATE UNIQUE INDEX finance_categories_name_idx ON finance_categories (workspace_id, kind, lower(name));

CREATE TABLE finance_debts (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id    uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    kind            text        NOT NULL CHECK (kind IN ('lend', 'borrow')),
    counterparty    text        NOT NULL CHECK (char_length(counterparty) BETWEEN 1 AND 100),
    currency        text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    principal_minor bigint      NOT NULL CHECK (principal_minor > 0),
    opened_on       date        NOT NULL,
    due_on          date,
    account_id      uuid        NOT NULL,
    note            text        NOT NULL DEFAULT '',
    version         bigint      NOT NULL DEFAULT 1,
    created_by      uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at      timestamptz NOT NULL DEFAULT now(),
    voided_at       timestamptz,
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    UNIQUE (id, workspace_id)
);
CREATE INDEX finance_debts_workspace_idx ON finance_debts (workspace_id, opened_on DESC);

CREATE TABLE finance_debt_payments (
    id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id         uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    debt_id              uuid        NOT NULL,
    paid_on              date        NOT NULL,
    account_id           uuid        NOT NULL,
    principal_minor      bigint      NOT NULL CHECK (principal_minor >= 0),
    interest_minor       bigint      NOT NULL CHECK (interest_minor >= 0),
    fee_minor            bigint      NOT NULL CHECK (fee_minor >= 0),
    interest_category_id uuid,
    fee_category_id      uuid,
    note                 text        NOT NULL DEFAULT '',
    version              bigint      NOT NULL DEFAULT 1,
    created_by           uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at           timestamptz NOT NULL DEFAULT now(),
    voided_at            timestamptz,
    CHECK (principal_minor + interest_minor + fee_minor > 0),
    FOREIGN KEY (debt_id, workspace_id) REFERENCES finance_debts (id, workspace_id),
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    UNIQUE (id, workspace_id)
);
CREATE INDEX finance_debt_payments_debt_idx ON finance_debt_payments (debt_id);

CREATE TABLE finance_debt_adjustments (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    debt_id      uuid        NOT NULL,
    delta_minor  bigint      NOT NULL CHECK (delta_minor <> 0),
    reason       text        NOT NULL CHECK (char_length(reason) BETWEEN 1 AND 200),
    created_by   uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (debt_id, workspace_id) REFERENCES finance_debts (id, workspace_id)
);
CREATE INDEX finance_debt_adjustments_debt_idx ON finance_debt_adjustments (debt_id);

CREATE TABLE finance_transactions (
    id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id             uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    type                     text        NOT NULL CHECK (type IN ('income', 'expense', 'transfer', 'refund')),
    amount_minor             bigint      NOT NULL CHECK (amount_minor > 0),
    currency                 text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    occurred_on              date        NOT NULL,
    note                     text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    paid_by                  uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_by               uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    account_id               uuid,
    from_account_id          uuid,
    to_account_id            uuid,
    fee_minor                bigint      NOT NULL DEFAULT 0 CHECK (fee_minor >= 0),
    fee_account_id           uuid,
    refund_of_transaction_id uuid,
    -- The interest / fee transaction of a debt payment.
    debt_payment_id          uuid,
    version                  bigint      NOT NULL DEFAULT 1,
    created_at               timestamptz NOT NULL DEFAULT now(),
    updated_at               timestamptz NOT NULL DEFAULT now(),
    voided_at                timestamptz,
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    FOREIGN KEY (from_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    FOREIGN KEY (to_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    FOREIGN KEY (fee_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    FOREIGN KEY (refund_of_transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id),
    FOREIGN KEY (debt_payment_id, workspace_id) REFERENCES finance_debt_payments (id, workspace_id),
    CHECK (
        (type IN ('income', 'expense', 'refund') AND account_id IS NOT NULL AND from_account_id IS NULL AND to_account_id IS NULL AND fee_minor = 0)
        OR (type = 'transfer' AND account_id IS NULL AND from_account_id IS NOT NULL AND to_account_id IS NOT NULL
            AND from_account_id <> to_account_id AND (fee_minor = 0 OR fee_account_id IS NOT NULL))
    ),
    CHECK ((type = 'refund') = (refund_of_transaction_id IS NOT NULL)),
    UNIQUE (id, workspace_id),
    UNIQUE (id, workspace_id, type)
);
CREATE INDEX finance_transactions_list_idx ON finance_transactions (workspace_id, occurred_on DESC, id DESC);
CREATE INDEX finance_transactions_account_idx ON finance_transactions (account_id) WHERE account_id IS NOT NULL;
CREATE INDEX finance_transactions_refund_idx ON finance_transactions (refund_of_transaction_id) WHERE refund_of_transaction_id IS NOT NULL;

CREATE TABLE finance_transaction_splits (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    transaction_id   uuid   NOT NULL,
    workspace_id     uuid   NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    transaction_type text   NOT NULL,
    category_id      uuid   NOT NULL,
    split_kind       text   GENERATED ALWAYS AS (CASE WHEN transaction_type = 'income' THEN 'income' ELSE 'expense' END) STORED,
    amount_minor     bigint NOT NULL CHECK (amount_minor > 0),
    note             text   NOT NULL DEFAULT '' CHECK (char_length(note) <= 200),
    -- The split belongs to the workspace of its transaction, the category has the workspace and the kind of it:
    -- an expense takes expense categories only, an income income ones; a transfer (its fee) and a refund take
    -- expense categories.
    FOREIGN KEY (transaction_id, workspace_id, transaction_type) REFERENCES finance_transactions (id, workspace_id, type) ON DELETE CASCADE,
    FOREIGN KEY (category_id, workspace_id, split_kind) REFERENCES finance_categories (id, workspace_id, kind),
    UNIQUE (transaction_id, category_id)
);
CREATE INDEX finance_transaction_splits_category_idx ON finance_transaction_splits (category_id);

-- The splits of a transaction add up to its amount (a transfer: to its fee). Checked at commit, so the rows can be
-- inserted one by one in the same database transaction.
CREATE FUNCTION finance_check_splits() RETURNS trigger AS $$
DECLARE
    t_id uuid;
    t    finance_transactions%ROWTYPE;
    s    bigint;
    n    int;
    want bigint;
BEGIN
    IF TG_TABLE_NAME = 'finance_transactions' THEN
        t_id := NEW.id;
    ELSE
        t_id := COALESCE(NEW.transaction_id, OLD.transaction_id);
    END IF;
    SELECT * INTO t FROM finance_transactions WHERE id = t_id;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    SELECT COALESCE(sum(amount_minor), 0), count(*) INTO s, n FROM finance_transaction_splits WHERE transaction_id = t_id;
    want := CASE WHEN t.type = 'transfer' THEN t.fee_minor ELSE t.amount_minor END;
    IF s <> want OR n > 20 OR (want > 0 AND n = 0) THEN
        RAISE EXCEPTION 'splits of transaction % add up to % (%), want %', t_id, s, n, want USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;
CREATE CONSTRAINT TRIGGER finance_transactions_splits_check AFTER INSERT OR UPDATE OF amount_minor, fee_minor ON finance_transactions
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION finance_check_splits();
CREATE CONSTRAINT TRIGGER finance_splits_check AFTER INSERT OR UPDATE OR DELETE ON finance_transaction_splits
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION finance_check_splits();

CREATE TABLE finance_ledger_entries (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id      uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    account_id        uuid        NOT NULL,
    entry_type        text        NOT NULL CHECK (entry_type IN ('opening_balance', 'income', 'expense', 'refund',
                                      'transfer_out', 'transfer_in', 'adjustment', 'lend', 'borrow', 'debt_repayment')),
    -- The literal side. The class of the account decides the reading: an asset is credits - debits, a credit card
    -- (liability) is debits - credits.
    direction         text        NOT NULL CHECK (direction IN ('credit', 'debit')),
    amount_minor      bigint      NOT NULL CHECK (amount_minor > 0),
    currency          text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    occurred_on       date        NOT NULL,
    transaction_id    uuid,
    debt_id           uuid,
    debt_payment_id   uuid,
    reverses_entry_id uuid REFERENCES finance_ledger_entries (id),
    reason            text        NOT NULL DEFAULT '' CHECK (char_length(reason) <= 200),
    posted_by         uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    posted_at         timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id),
    FOREIGN KEY (transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id),
    FOREIGN KEY (debt_id, workspace_id) REFERENCES finance_debts (id, workspace_id),
    FOREIGN KEY (debt_payment_id, workspace_id) REFERENCES finance_debt_payments (id, workspace_id),
    -- Exactly one of the three links, except the opening balance and the adjustment which have none.
    CHECK (
        (entry_type IN ('opening_balance', 'adjustment')
            AND transaction_id IS NULL AND debt_id IS NULL AND debt_payment_id IS NULL)
        OR (entry_type NOT IN ('opening_balance', 'adjustment')
            AND (transaction_id IS NOT NULL)::int + (debt_id IS NOT NULL)::int + (debt_payment_id IS NOT NULL)::int = 1)
    ),
    CHECK (entry_type <> 'adjustment' OR char_length(reason) > 0)
);
CREATE INDEX finance_ledger_account_idx ON finance_ledger_entries (account_id, occurred_on, id);
CREATE INDEX finance_ledger_transaction_idx ON finance_ledger_entries (transaction_id) WHERE transaction_id IS NOT NULL;
CREATE INDEX finance_ledger_debt_idx ON finance_ledger_entries (debt_id) WHERE debt_id IS NOT NULL;
CREATE INDEX finance_ledger_workspace_idx ON finance_ledger_entries (workspace_id, occurred_on);

-- Posted entries are immutable: a correction is a new (reversing) entry. The only exception is the cascade of
-- deleting a whole workspace: a DELETE is allowed once the workspace row is gone.
CREATE FUNCTION finance_ledger_immutable() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'ledger entries are immutable (%)', TG_OP USING ERRCODE = '23514';
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER finance_ledger_immutable BEFORE UPDATE OR DELETE ON finance_ledger_entries
    FOR EACH ROW EXECUTE FUNCTION finance_ledger_immutable();

-- Budgets are effective-dated rules: the budget of a month is the rule whose period contains it, so changing a
-- budget never rewrites an earlier month. Only effective_to may change (to close the rule).
CREATE TABLE finance_budget_rules (
    id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id   uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    -- NULL = the workspace budget.
    category_id    uuid,
    amount_minor   bigint      NOT NULL CHECK (amount_minor >= 0),
    effective_from date        NOT NULL CHECK (effective_from = date_trunc('month', effective_from)::date),
    -- Exclusive; NULL = open-ended.
    effective_to   date        CHECK (effective_to = date_trunc('month', effective_to)::date),
    created_by     uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at     timestamptz NOT NULL DEFAULT now(),
    CHECK (effective_to IS NULL OR effective_to > effective_from),
    FOREIGN KEY (category_id) REFERENCES finance_categories (id),
    EXCLUDE USING gist (
        workspace_id WITH =,
        (COALESCE(category_id, '00000000-0000-0000-0000-000000000000'::uuid)) WITH =,
        daterange(effective_from, effective_to, '[)') WITH &&
    )
);
CREATE INDEX finance_budget_rules_workspace_idx ON finance_budget_rules (workspace_id, category_id, effective_from);

CREATE FUNCTION finance_budget_rules_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF (NEW.id, NEW.workspace_id, NEW.category_id, NEW.amount_minor, NEW.effective_from, NEW.created_by)
            IS DISTINCT FROM (OLD.id, OLD.workspace_id, OLD.category_id, OLD.amount_minor, OLD.effective_from, OLD.created_by) THEN
            RAISE EXCEPTION 'a budget rule changes only its effective_to' USING ERRCODE = '23514';
        END IF;
        RETURN NEW;
    END IF;
    -- DELETE: a rule that already covered a past month is history. The cascade of a deleted workspace is allowed.
    IF OLD.effective_from < date_trunc('month', now())::date
       AND EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
        RAISE EXCEPTION 'a budget rule that covered a past month cannot be deleted' USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER finance_budget_rules_guard BEFORE UPDATE OR DELETE ON finance_budget_rules
    FOR EACH ROW EXECUTE FUNCTION finance_budget_rules_guard();

-- Quick-add preferences of one user (never workspace-level: one member's habits must not reorder another's).
CREATE TABLE finance_user_usage (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    user_id      uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    kind         text        NOT NULL CHECK (kind IN ('account', 'category', 'payer')),
    subject_id   uuid        NOT NULL,
    last_used_at timestamptz NOT NULL DEFAULT now(),
    use_count    bigint      NOT NULL DEFAULT 1,
    PRIMARY KEY (workspace_id, user_id, kind, subject_id)
);

-- Idempotency of the creating writes: recorded in the same database transaction as the write.
CREATE TABLE finance_idempotency_keys (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    user_id      uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    key          uuid        NOT NULL,
    rpc          text        NOT NULL,
    request_hash bytea       NOT NULL,
    result       jsonb       NOT NULL DEFAULT '{}',
    created_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (workspace_id, user_id, key)
);
CREATE INDEX finance_idempotency_keys_created_idx ON finance_idempotency_keys (created_at);
