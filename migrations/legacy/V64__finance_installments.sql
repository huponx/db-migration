-- Credit card installments + account initialization.
--
-- INVARIANTS (the code and Reconcile hold them; the CHECKs here are the part the database can hold):
-- 1. A plan is METADATA + SCHEDULE, not an account. No plan, period or payment row ever posts a ledger entry by itself;
--    only real transactions (expense, transfer) move balances.
-- 2. bank_conversion links an existing posted expense of the card (original_transaction_id) or is imported: no second
--    expense for the conversion. merchant/full_upfront creates (or links) the purchase expense once. merchant/
--    monthly_charges has no expense until a real charge is recorded on a period (charge_account_id is the account the
--    merchant debits: the card, or a bank/wallet/cash account; it is never the account a period is paid from).
-- 3. Paying a period is an ordinary transfer bank -> card; finance_installment_payments only ALLOCATES (part of) a
--    transfer to a period. paid_minor/status of a period are written by one function only (store recomputePeriod).
-- 4. Every plan, imported or not, materialises ALL installment_count periods. For an import (paid_count = k) periods
--    1..k are historical (paid, no payment rows, no entries), the rest planned; the remaining principal is already in
--    the card's opening balance and is never added again.
-- 5. Plans with any linked transaction are never hard-deleted (cancel only). plan_type is immutable.
CREATE TABLE finance_installment_plans (
    id                     uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id           uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    -- the credit card the plan belongs to
    account_id             uuid        NOT NULL,
    -- merchant + monthly_charges only: the account the merchant debits on each charge
    charge_account_id      uuid,
    plan_type              text        NOT NULL CHECK (plan_type IN ('bank_conversion', 'merchant')),
    collection_method      text        CHECK (collection_method IN ('full_upfront', 'monthly_charges')),
    name                   text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    currency               text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    principal_minor        bigint      NOT NULL CHECK (principal_minor > 0),
    interest_total_minor   bigint      NOT NULL DEFAULT 0 CHECK (interest_total_minor >= 0),
    interest_bps           integer     CHECK (interest_bps >= 0),
    fee_minor              bigint      NOT NULL DEFAULT 0 CHECK (fee_minor >= 0),
    fee_kind               text        NOT NULL DEFAULT 'conversion' CHECK (fee_kind IN ('conversion', 'merchant')),
    fee_treatment          text        NOT NULL DEFAULT 'included_in_installment'
                                       CHECK (fee_treatment IN ('charged_to_card', 'paid_from_bank', 'included_in_installment')),
    installment_count      integer     NOT NULL CHECK (installment_count BETWEEN 2 AND 120),
    first_due_on           date        NOT NULL,
    original_transaction_id uuid,
    -- the one expense of interest + fee posted at creation (charged_to_card / paid_from_bank)
    fee_transaction_id     uuid,
    imported               boolean     NOT NULL DEFAULT false,
    opening_remaining_minor bigint,
    paid_count_at_import   integer,
    status                 text        NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'settled', 'cancelled')),
    settled_at             timestamptz,
    cancelled_at           timestamptz,
    note                   text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    version                bigint      NOT NULL DEFAULT 1,
    created_by             uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at             timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id, workspace_id),
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (charge_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (original_transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (fee_transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    CHECK (plan_type = 'merchant' OR collection_method IS NULL),
    CHECK (plan_type = 'bank_conversion' OR collection_method IS NOT NULL),
    CHECK ((plan_type = 'merchant' AND collection_method = 'monthly_charges') = (charge_account_id IS NOT NULL)),
    CHECK (plan_type <> 'bank_conversion' OR original_transaction_id IS NOT NULL OR imported),
    CHECK (imported = (opening_remaining_minor IS NOT NULL) AND imported = (paid_count_at_import IS NOT NULL))
);
CREATE INDEX finance_installment_plans_account_idx ON finance_installment_plans (workspace_id, account_id, status);
CREATE INDEX finance_installment_plans_charge_idx ON finance_installment_plans (charge_account_id) WHERE charge_account_id IS NOT NULL;
-- a purchase belongs to at most one live plan
CREATE UNIQUE INDEX finance_installment_plans_original_idx ON finance_installment_plans (original_transaction_id)
    WHERE original_transaction_id IS NOT NULL AND status <> 'cancelled';

CREATE TABLE finance_installment_periods (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    plan_id                 uuid        NOT NULL,
    workspace_id            uuid        NOT NULL,
    seq                     integer     NOT NULL CHECK (seq >= 1),
    due_on                  date        NOT NULL,
    principal_minor         bigint      NOT NULL CHECK (principal_minor >= 0),
    interest_minor          bigint      NOT NULL DEFAULT 0 CHECK (interest_minor >= 0),
    fee_minor               bigint      NOT NULL DEFAULT 0 CHECK (fee_minor >= 0),
    amount_due_minor        bigint      NOT NULL,
    historical              boolean     NOT NULL DEFAULT false,
    charged_on              date,
    -- monthly_charges: the expense of the charge
    charge_transaction_id   uuid,
    -- the expense of the interest + fee of the period (included_in_installment), when it was marked charged
    accrual_transaction_id  uuid,
    -- a charge debited straight from a bank/wallet/cash account settles the period at once: no allocation row
    direct_paid_minor       bigint      NOT NULL DEFAULT 0 CHECK (direct_paid_minor >= 0),
    -- written ONLY by recomputePeriod: direct_paid_minor + the non-voided allocations of the period
    paid_minor              bigint      NOT NULL DEFAULT 0 CHECK (paid_minor >= 0),
    waived_minor            bigint      NOT NULL DEFAULT 0 CHECK (waived_minor >= 0),
    status                  text        NOT NULL DEFAULT 'planned'
                                        CHECK (status IN ('planned', 'charged', 'partially_paid', 'paid', 'waived', 'cancelled')),
    due_notified_at         timestamptz,
    overdue_notified_at     timestamptz,
    UNIQUE (plan_id, seq),
    UNIQUE (id, workspace_id),
    FOREIGN KEY (plan_id, workspace_id) REFERENCES finance_installment_plans (id, workspace_id) ON DELETE CASCADE DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (charge_transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (accrual_transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    CHECK (amount_due_minor = principal_minor + interest_minor + fee_minor),
    CHECK (paid_minor + waived_minor <= amount_due_minor)
);
CREATE INDEX finance_installment_periods_due_idx ON finance_installment_periods (due_on, id)
    WHERE status IN ('planned', 'charged', 'partially_paid');

-- Allocations of a transfer to periods (never a ledger entry).
CREATE TABLE finance_installment_payments (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id     uuid        NOT NULL,
    plan_id          uuid        NOT NULL,
    period_id        uuid        NOT NULL,
    transaction_id   uuid        NOT NULL,
    transaction_type text        NOT NULL DEFAULT 'transfer' CHECK (transaction_type = 'transfer'),
    amount_minor     bigint      NOT NULL CHECK (amount_minor > 0),
    created_by       uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at       timestamptz NOT NULL DEFAULT now(),
    voided_at        timestamptz,
    FOREIGN KEY (plan_id, workspace_id) REFERENCES finance_installment_plans (id, workspace_id) ON DELETE CASCADE DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (period_id, workspace_id) REFERENCES finance_installment_periods (id, workspace_id) ON DELETE CASCADE DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (transaction_id, workspace_id, transaction_type) REFERENCES finance_transactions (id, workspace_id, type) DEFERRABLE INITIALLY IMMEDIATE
);
-- the same transfer cannot be allocated to the same period twice
CREATE UNIQUE INDEX finance_installment_payments_dup_idx ON finance_installment_payments (transaction_id, period_id) WHERE voided_at IS NULL;
CREATE INDEX finance_installment_payments_period_idx ON finance_installment_payments (period_id);
CREATE INDEX finance_installment_payments_tx_idx ON finance_installment_payments (transaction_id) WHERE voided_at IS NULL;

-- Early settlement of a plan: every amount is a named input; actual_settlement is confirmed against its parts.
CREATE TABLE finance_installment_settlements (
    id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id             uuid        NOT NULL,
    plan_id                  uuid        NOT NULL,
    settled_on               date        NOT NULL,
    principal_settled_minor  bigint      NOT NULL CHECK (principal_settled_minor >= 0),
    principal_waived_minor   bigint      NOT NULL CHECK (principal_waived_minor >= 0),
    interest_billed_minor    bigint      NOT NULL CHECK (interest_billed_minor >= 0),
    interest_waived_minor    bigint      NOT NULL CHECK (interest_waived_minor >= 0),
    fee_minor                bigint      NOT NULL CHECK (fee_minor >= 0),
    fee_treatment            text        CHECK (fee_treatment IN ('charged_to_card', 'paid_from_bank')),
    actual_settlement_minor  bigint      NOT NULL CHECK (actual_settlement_minor >= 0),
    transfer_transaction_id  uuid,
    transfer_created         boolean     NOT NULL DEFAULT false,
    transfer_allocated_minor bigint      NOT NULL DEFAULT 0 CHECK (transfer_allocated_minor >= 0),
    interest_expense_tx_id   uuid,
    fee_expense_tx_id        uuid,
    created_by               uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at               timestamptz NOT NULL DEFAULT now(),
    voided_at                timestamptz,
    CHECK (actual_settlement_minor = principal_settled_minor + interest_billed_minor + fee_minor),
    FOREIGN KEY (plan_id, workspace_id) REFERENCES finance_installment_plans (id, workspace_id) ON DELETE CASCADE DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (transfer_transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (interest_expense_tx_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    FOREIGN KEY (fee_expense_tx_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE
);
CREATE UNIQUE INDEX finance_installment_settlements_plan_idx ON finance_installment_settlements (plan_id) WHERE voided_at IS NULL;
CREATE INDEX finance_installment_settlements_tx_idx ON finance_installment_settlements (transfer_transaction_id) WHERE voided_at IS NULL;

ALTER TABLE finance_settings ADD COLUMN notify_installment boolean NOT NULL DEFAULT true;

-- Account initialization: the day the account starts to be used (its opening entry is dated with it).
ALTER TABLE finance_accounts ADD COLUMN opened_on date;

-- A debt that already existed when the user started: its principal is the REMAINING principal and no lend/borrow entry
-- is posted (the money moved before the app). The schedule is informational: reminders only, no ledger.
ALTER TABLE finance_debts ADD COLUMN existing boolean NOT NULL DEFAULT false;
CREATE TABLE finance_debt_schedule (
    debt_id         uuid    NOT NULL REFERENCES finance_debts (id) ON DELETE CASCADE,
    workspace_id    uuid    NOT NULL,
    seq             integer NOT NULL CHECK (seq >= 1),
    due_on          date    NOT NULL,
    principal_minor bigint  NOT NULL CHECK (principal_minor > 0),
    status          text    NOT NULL DEFAULT 'planned' CHECK (status IN ('planned', 'done', 'cancelled')),
    PRIMARY KEY (debt_id, seq),
    FOREIGN KEY (debt_id, workspace_id) REFERENCES finance_debts (id, workspace_id) ON DELETE CASCADE DEFERRABLE INITIALLY IMMEDIATE
);
