-- Savings interest and term deposits.
--
-- * finance_accounts.type gets 'term_deposit'. A term deposit is an asset account with exactly one contract
--   (finance_deposit_contracts); a savings account may carry interest terms. Interest is never stored as money: only the
--   interest a bank really paid is posted, as an income transaction, and linked here by finance_interest_receipts.
-- * One interval convention for dates: half-open [effective_from, effective_to), effective_to NULL = open-ended.

ALTER TABLE finance_accounts DROP CONSTRAINT finance_accounts_type_check;
ALTER TABLE finance_accounts ADD CONSTRAINT finance_accounts_type_check
    CHECK (type = ANY (ARRAY['cash', 'bank', 'ewallet', 'savings', 'other', 'credit_card', 'term_deposit']));
ALTER TABLE finance_accounts ADD CONSTRAINT finance_accounts_term_deposit_asset CHECK (type <> 'term_deposit' OR class = 'asset');

ALTER TABLE finance_settings ADD COLUMN notify_deposits boolean NOT NULL DEFAULT true;

-- ---- interest terms (rate history) ----------------------------------------------------------------------------------

CREATE TABLE finance_account_interest_terms (
    id                       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id             uuid NOT NULL,
    account_id               uuid NOT NULL,
    annual_rate_pct          numeric(9, 6) NOT NULL CHECK (annual_rate_pct >= 0 AND annual_rate_pct <= 100),
    calculation_method       text NOT NULL CHECK (calculation_method IN ('simple', 'compound')),
    day_count                text NOT NULL CHECK (day_count IN ('actual_365', 'actual_360', 'thirty_360_us', 'thirty_e_360')),
    capitalization_frequency text NOT NULL CHECK (capitalization_frequency IN ('none', 'daily', 'monthly', 'quarterly', 'yearly')),
    accrual_frequency        text NOT NULL DEFAULT 'daily' CHECK (accrual_frequency = 'daily'),
    payout_frequency         text CHECK (payout_frequency IN ('monthly', 'quarterly', 'maturity')),
    interest_destination     text CHECK (interest_destination IN ('in_account', 'external')),
    effective_from           date NOT NULL,
    effective_to             date,
    created_by               uuid NOT NULL,
    created_at               timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id, workspace_id),
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE,
    CHECK (effective_to IS NULL OR effective_to > effective_from),
    CHECK ((calculation_method = 'simple') = (capitalization_frequency = 'none')),
    -- no two rows of an account overlap
    EXCLUDE USING gist (account_id WITH =, daterange(effective_from, effective_to, '[)') WITH &&)
);
CREATE INDEX finance_interest_terms_account_idx ON finance_account_interest_terms (account_id, effective_from);

-- consecutive rows touch exactly: the row before a row ends on the day the row starts (no gap)
CREATE FUNCTION finance_interest_terms_gap() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE prev_to date; prev_found boolean;
BEGIN
    SELECT true, t.effective_to INTO prev_found, prev_to FROM finance_account_interest_terms t
        WHERE t.account_id = NEW.account_id AND t.effective_from < NEW.effective_from
        ORDER BY t.effective_from DESC LIMIT 1;
    IF prev_found AND prev_to IS DISTINCT FROM NEW.effective_from THEN
        RAISE EXCEPTION 'interest terms of the account have a gap before %', NEW.effective_from USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER finance_interest_terms_gap AFTER INSERT OR UPDATE ON finance_account_interest_terms
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION finance_interest_terms_gap();

-- ---- deposit contracts ----------------------------------------------------------------------------------------------

CREATE TABLE finance_deposit_contracts (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id            uuid NOT NULL,
    account_id              uuid NOT NULL,
    principal_minor         bigint NOT NULL CHECK (principal_minor > 0),
    start_date              date NOT NULL,
    maturity_date           date NOT NULL,
    maturity_source         text NOT NULL DEFAULT 'bank_contract' CHECK (maturity_source IN ('bank_contract', 'computed')),
    term_months             integer CHECK (term_months > 0),
    status                  text NOT NULL DEFAULT 'active'
                            CHECK (status IN ('active', 'matured', 'renewed', 'closed', 'early_withdrawn', 'cancelled')),
    maturity_instruction    text NOT NULL CHECK (maturity_instruction IN ('payout', 'renew_principal', 'renew_principal_and_interest')),
    early_withdrawal_policy text NOT NULL DEFAULT 'custom' CHECK (early_withdrawal_policy IN ('not_allowed', 'penalty', 'forfeit_interest', 'custom')),
    early_note              text NOT NULL DEFAULT '' CHECK (char_length(early_note) <= 500),
    rate_type               text NOT NULL DEFAULT 'fixed' CHECK (rate_type IN ('fixed', 'floating')),
    rate_adjustment_policy  text CHECK (rate_adjustment_policy IN ('manual_notice', 'periodic_reset')),
    rate_reset_frequency    text CHECK (rate_reset_frequency IN ('monthly', 'quarterly', 'semiannual', 'yearly')),
    auto_renew              boolean NOT NULL DEFAULT false,
    auto_renew_by           uuid,
    auto_renew_terms        jsonb,
    interest_account_id     uuid,
    payout_account_id       uuid,
    renewed_from            uuid,
    renewed_into            uuid,
    closed_on               date,
    version                 bigint NOT NULL DEFAULT 1,
    created_by              uuid NOT NULL,
    created_at              timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id, workspace_id),
    UNIQUE (account_id),
    UNIQUE (renewed_from),
    UNIQUE (renewed_into),
    FOREIGN KEY (account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) ON DELETE RESTRICT DEFERRABLE,
    FOREIGN KEY (interest_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE,
    FOREIGN KEY (payout_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE,
    FOREIGN KEY (renewed_from, workspace_id) REFERENCES finance_deposit_contracts (id, workspace_id) DEFERRABLE INITIALLY DEFERRED,
    FOREIGN KEY (renewed_into, workspace_id) REFERENCES finance_deposit_contracts (id, workspace_id) DEFERRABLE INITIALLY DEFERRED,
    CHECK (maturity_date > start_date),
    CHECK (renewed_from IS DISTINCT FROM id AND renewed_into IS DISTINCT FROM id),
    CHECK ((status = 'renewed') = (renewed_into IS NOT NULL)),
    CHECK ((rate_type = 'fixed') = (rate_adjustment_policy IS NULL)),
    CHECK ((rate_adjustment_policy = 'periodic_reset') = (rate_reset_frequency IS NOT NULL)),
    CHECK (auto_renew = false OR (auto_renew_terms IS NOT NULL AND auto_renew_by IS NOT NULL))
);

-- both directions of a renewal agree: A.renewed_into = B  <=>  B.renewed_from = A, in the same workspace, on two accounts
CREATE FUNCTION finance_deposit_renewal_links() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE other finance_deposit_contracts%ROWTYPE;
BEGIN
    IF NEW.renewed_into IS NOT NULL THEN
        SELECT * INTO other FROM finance_deposit_contracts WHERE id = NEW.renewed_into;
        IF NOT FOUND OR other.renewed_from IS DISTINCT FROM NEW.id OR other.workspace_id <> NEW.workspace_id OR other.account_id = NEW.account_id THEN
            RAISE EXCEPTION 'deposit contract % renewed_into % is not linked back', NEW.id, NEW.renewed_into USING ERRCODE = '23514';
        END IF;
    END IF;
    IF NEW.renewed_from IS NOT NULL THEN
        SELECT * INTO other FROM finance_deposit_contracts WHERE id = NEW.renewed_from;
        IF NOT FOUND OR other.renewed_into IS DISTINCT FROM NEW.id OR other.workspace_id <> NEW.workspace_id OR other.account_id = NEW.account_id THEN
            RAISE EXCEPTION 'deposit contract % renewed_from % is not linked back', NEW.id, NEW.renewed_from USING ERRCODE = '23514';
        END IF;
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER finance_deposit_renewal_links AFTER INSERT OR UPDATE ON finance_deposit_contracts
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION finance_deposit_renewal_links();

-- a contract belongs to a term-deposit account (and a term-deposit account is only created together with its contract)
CREATE FUNCTION finance_deposit_contract_account() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE kind text;
BEGIN
    SELECT type INTO kind FROM finance_accounts WHERE id = NEW.account_id AND workspace_id = NEW.workspace_id;
    IF kind IS DISTINCT FROM 'term_deposit' THEN
        RAISE EXCEPTION 'a deposit contract needs a term_deposit account' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER finance_deposit_contract_account BEFORE INSERT ON finance_deposit_contracts
    FOR EACH ROW EXECUTE FUNCTION finance_deposit_contract_account();

-- ---- renewal proposals (the operation record of a renewal at maturity) ---------------------------------------------

CREATE TABLE finance_deposit_renewal_proposals (
    id                           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id                 uuid NOT NULL,
    contract_id                  uuid NOT NULL,
    maturity_date                date NOT NULL,
    instruction                  text NOT NULL CHECK (instruction IN ('payout', 'renew_principal', 'renew_principal_and_interest')),
    mode                         text NOT NULL CHECK (mode IN ('confirm', 'auto_principal')),
    status                       text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'executing', 'executed', 'dismissed', 'failed', 'superseded')),
    proposed_principal_minor     bigint NOT NULL CHECK (proposed_principal_minor > 0),
    ledger_balance_snapshot_minor bigint NOT NULL,
    interest_known               boolean NOT NULL DEFAULT false,
    proposed_terms               jsonb,
    result_contract_id           uuid,
    attempts                     integer NOT NULL DEFAULT 0,
    next_attempt_at              timestamptz,
    failure_reason               text,
    created_at                   timestamptz NOT NULL DEFAULT now(),
    resolved_at                  timestamptz,
    resolved_by                  uuid,
    UNIQUE (contract_id),
    FOREIGN KEY (contract_id, workspace_id) REFERENCES finance_deposit_contracts (id, workspace_id) ON DELETE RESTRICT DEFERRABLE,
    FOREIGN KEY (result_contract_id, workspace_id) REFERENCES finance_deposit_contracts (id, workspace_id) DEFERRABLE
);
CREATE INDEX finance_deposit_proposals_open_idx ON finance_deposit_renewal_proposals (workspace_id, created_at)
    WHERE status IN ('pending', 'failed');

-- ---- audit trail ----------------------------------------------------------------------------------------------------

CREATE TABLE finance_deposit_events (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id  uuid NOT NULL,
    contract_id   uuid NOT NULL,
    event_type    text NOT NULL CHECK (event_type IN ('opened', 'rate_changed', 'terms_corrected', 'interest_recorded', 'matured', 'settled',
                                                       'renewed', 'early_withdrawn', 'cancelled', 'early_withdrawal_override', 'auto_renew_changed')),
    occurred_on   date NOT NULL,
    note          text NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    details       jsonb NOT NULL DEFAULT '{}'::jsonb,
    operation_key uuid NOT NULL,
    created_by    uuid NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    UNIQUE (id, workspace_id),
    UNIQUE (workspace_id, contract_id, event_type, operation_key),
    FOREIGN KEY (contract_id, workspace_id) REFERENCES finance_deposit_contracts (id, workspace_id) ON DELETE RESTRICT DEFERRABLE
);
CREATE INDEX finance_deposit_events_contract_idx ON finance_deposit_events (contract_id, occurred_on, created_at);

-- the transactions an event created. A transaction may be linked from two events (a renewal transfer is the old contract's
-- renewal_transfer_out and the new contract's funding), but each role only once.
CREATE TABLE finance_deposit_event_transactions (
    event_id       uuid NOT NULL REFERENCES finance_deposit_events (id) ON DELETE CASCADE,
    workspace_id   uuid NOT NULL,
    transaction_id uuid NOT NULL,
    role           text NOT NULL CHECK (role IN ('funding', 'principal_transfer', 'interest_income', 'deduction', 'renewal_transfer_out', 'interest_transfer')),
    PRIMARY KEY (event_id, transaction_id),
    UNIQUE (transaction_id, role),
    FOREIGN KEY (transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) ON DELETE RESTRICT DEFERRABLE
);
CREATE INDEX finance_deposit_event_tx_idx ON finance_deposit_event_transactions (transaction_id);

-- ---- interest receipts (real interest, linked to what earned it) ----------------------------------------------------

CREATE TABLE finance_interest_receipts (
    transaction_id    uuid PRIMARY KEY,
    workspace_id      uuid NOT NULL,
    source_account_id uuid NOT NULL,
    contract_id       uuid,
    period_from       date NOT NULL,
    period_to         date NOT NULL,
    scope_id          uuid GENERATED ALWAYS AS (COALESCE(contract_id, source_account_id)) STORED,
    created_at        timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (transaction_id, workspace_id) REFERENCES finance_transactions (id, workspace_id) ON DELETE RESTRICT DEFERRABLE,
    FOREIGN KEY (source_account_id, workspace_id) REFERENCES finance_accounts (id, workspace_id) DEFERRABLE,
    FOREIGN KEY (contract_id, workspace_id) REFERENCES finance_deposit_contracts (id, workspace_id) DEFERRABLE,
    CHECK (period_to > period_from)
);
CREATE INDEX finance_interest_receipts_scope_idx ON finance_interest_receipts (scope_id, period_from);
CREATE INDEX finance_interest_receipts_source_idx ON finance_interest_receipts (source_account_id);

-- whether a receipt counts is derived from its transaction (voided_at), never stored a second time
CREATE VIEW finance_active_interest_receipts AS
    SELECT r.* FROM finance_interest_receipts r
    JOIN finance_transactions t ON t.id = r.transaction_id AND t.workspace_id = r.workspace_id
    WHERE t.voided_at IS NULL;

-- a savings receipt has no contract; a term-deposit receipt has the contract of its account
CREATE FUNCTION finance_interest_receipt_source() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE kind text; owner uuid;
BEGIN
    SELECT type INTO kind FROM finance_accounts WHERE id = NEW.source_account_id AND workspace_id = NEW.workspace_id;
    IF kind = 'savings' THEN
        IF NEW.contract_id IS NOT NULL THEN
            RAISE EXCEPTION 'a savings interest receipt has no contract' USING ERRCODE = '23514';
        END IF;
    ELSIF kind = 'term_deposit' THEN
        IF NEW.contract_id IS NULL THEN
            RAISE EXCEPTION 'a term deposit interest receipt needs its contract' USING ERRCODE = '23514';
        END IF;
        SELECT account_id INTO owner FROM finance_deposit_contracts WHERE id = NEW.contract_id AND workspace_id = NEW.workspace_id;
        IF owner IS DISTINCT FROM NEW.source_account_id THEN
            RAISE EXCEPTION 'the contract of an interest receipt belongs to another account' USING ERRCODE = '23514';
        END IF;
    ELSE
        RAISE EXCEPTION 'interest receipts exist only for savings and term deposit accounts' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER finance_interest_receipt_source BEFORE INSERT ON finance_interest_receipts
    FOR EACH ROW EXECUTE FUNCTION finance_interest_receipt_source();

-- a backstop for the store's own check: two receipts of one scope (account or contract) may not overlap while both
-- transactions stand (a voided one frees its period)
CREATE FUNCTION finance_interest_receipt_overlap() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF EXISTS (SELECT 1 FROM finance_transactions t WHERE t.id = NEW.transaction_id AND t.voided_at IS NOT NULL) THEN
        RETURN NULL;
    END IF;
    IF EXISTS (
        SELECT 1 FROM finance_interest_receipts r
        JOIN finance_transactions t ON t.id = r.transaction_id AND t.workspace_id = r.workspace_id
        WHERE r.scope_id = NEW.scope_id AND r.transaction_id <> NEW.transaction_id AND t.voided_at IS NULL
          AND daterange(r.period_from, r.period_to, '[)') && daterange(NEW.period_from, NEW.period_to, '[)')) THEN
        RAISE EXCEPTION 'an interest receipt already covers part of % to %', NEW.period_from, NEW.period_to USING ERRCODE = '23P01';
    END IF;
    RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER finance_interest_receipt_overlap AFTER INSERT ON finance_interest_receipts
    DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION finance_interest_receipt_overlap();

-- ---- system categories used by the deposit workflows ----------------------------------------------------------------

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM finance_categories WHERE workspace_id IS NULL AND system_key = 'interest_received' AND kind = 'income' AND protected) THEN
        RAISE EXCEPTION 'the protected system income category interest_received is missing';
    END IF;
END $$;

INSERT INTO finance_categories (workspace_id, kind, name, system_key, position, protected) VALUES
    (NULL, 'expense', 'Early withdrawal fee', 'deposit_early_withdrawal_fee', 102, true),
    (NULL, 'expense', 'Interest withholding tax', 'deposit_withholding_tax', 104, true);
INSERT INTO finance_category_names (category_id, locale, name, workspace_id)
    SELECT c.id, v.locale, v.name, NULL FROM finance_categories c
    JOIN (VALUES ('deposit_early_withdrawal_fee', 'en', 'Early withdrawal fee'),
                 ('deposit_early_withdrawal_fee', 'vi', 'Phí rút trước hạn'),
                 ('deposit_withholding_tax', 'en', 'Interest withholding tax'),
                 ('deposit_withholding_tax', 'vi', 'Thuế khấu trừ trên lãi')) AS v(key, locale, name)
      ON v.key = c.system_key
    WHERE c.workspace_id IS NULL;
