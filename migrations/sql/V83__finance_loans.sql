-- Loans paid monthly: a debt can carry loan terms (method, rate, number of periods...). Without them it works as before.
-- The schedule (finance_debt_schedule) is DERIVED from the terms + the payments that are not voided (the code rebuilds it
-- whenever one changes); nothing here posts a ledger entry.
ALTER TABLE finance_debts
    ADD COLUMN loan_method             text CHECK (loan_method IN ('equal_principal', 'flat', 'annuity', 'interest_only')),
    -- initial yearly rate in basis points (1050 = 10.5%); the changes are in finance_debt_rate_steps
    ADD COLUMN rate_bps                integer CHECK (rate_bps BETWEEN 0 AND 1000000),
    -- number of periods, the grace ones included
    ADD COLUMN term_months             integer CHECK (term_months BETWEEN 1 AND 360),
    ADD COLUMN grace_months            integer NOT NULL DEFAULT 0 CHECK (grace_months >= 0),
    ADD COLUMN first_due_on            date,
    -- move a due date (of a period, or due_on of a debt without a loan) to the next working day
    ADD COLUMN next_business_day       boolean NOT NULL DEFAULT false,
    ADD COLUMN period_fee_minor        bigint  NOT NULL DEFAULT 0 CHECK (period_fee_minor >= 0),
    ADD COLUMN prepay_fee_bps          integer NOT NULL DEFAULT 0 CHECK (prepay_fee_bps BETWEEN 0 AND 10000),
    -- a loan entered by its contract: the first paid_periods_at_import periods are history
    ADD COLUMN loan_from_contract      boolean NOT NULL DEFAULT false,
    ADD COLUMN paid_periods_at_import  integer NOT NULL DEFAULT 0 CHECK (paid_periods_at_import >= 0),
    -- the balance the user (the bank) reported instead of the computed one
    ADD COLUMN opening_remaining_minor bigint  CHECK (opening_remaining_minor > 0),
    -- the balance the schedule is computed from, and when it was taken (created = the principal and the creation time;
    -- converted = the outstanding amount and the time of the conversion). Only payments after it count for the schedule.
    ADD COLUMN loan_base_minor         bigint  CHECK (loan_base_minor > 0),
    ADD COLUMN loan_base_at            timestamptz,
    ADD COLUMN prorate_first_period    boolean NOT NULL DEFAULT false,
    ADD COLUMN pay_account_id          uuid,
    ADD COLUMN prepay_mode             text NOT NULL DEFAULT 'recompute' CHECK (prepay_mode IN ('recompute', 'offset')),
    ADD FOREIGN KEY (pay_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE INITIALLY IMMEDIATE,
    ADD CONSTRAINT finance_debts_loan_all CHECK ((loan_method IS NULL) = (rate_bps IS NULL) AND (loan_method IS NULL) = (term_months IS NULL)
        AND (loan_method IS NULL) = (first_due_on IS NULL) AND (loan_method IS NULL) = (loan_base_minor IS NULL) AND (loan_method IS NULL) = (loan_base_at IS NULL));

-- the rate changes of a loan: the latest one on or before the day a period starts to accrue is the rate of that period
CREATE TABLE finance_debt_rate_steps (
    debt_id      uuid        NOT NULL,
    workspace_id uuid        NOT NULL,
    effective_on date        NOT NULL,
    rate_bps     integer     NOT NULL CHECK (rate_bps BETWEEN 0 AND 1000000),
    created_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (debt_id, effective_on),
    FOREIGN KEY (debt_id, workspace_id) REFERENCES finance_debts (id, workspace_id) ON DELETE CASCADE DEFERRABLE INITIALLY IMMEDIATE
);

-- the schedule rows now carry interest and fee, may have no principal (a period of interest only) and can be partly paid
ALTER TABLE finance_debt_schedule
    DROP CONSTRAINT finance_debt_schedule_principal_minor_check,
    ADD CONSTRAINT finance_debt_schedule_principal_minor_check CHECK (principal_minor >= 0),
    DROP CONSTRAINT finance_debt_schedule_status_check,
    ADD CONSTRAINT finance_debt_schedule_status_check CHECK (status IN ('planned', 'partially_paid', 'done', 'cancelled')),
    ADD COLUMN interest_minor       bigint  NOT NULL DEFAULT 0 CHECK (interest_minor >= 0),
    ADD COLUMN fee_minor            bigint  NOT NULL DEFAULT 0 CHECK (fee_minor >= 0),
    ADD COLUMN paid_principal_minor bigint  NOT NULL DEFAULT 0 CHECK (paid_principal_minor >= 0),
    -- a period of the contract paid before the app
    ADD COLUMN historical           boolean NOT NULL DEFAULT false;

-- the period a payment is for, and how a prepayment was applied (null = the default of the loan)
ALTER TABLE finance_debt_payments
    ADD COLUMN schedule_seq  integer CHECK (schedule_seq >= 1),
    ADD COLUMN prepay_effect text CHECK (prepay_effect IN ('recompute', 'offset'));
