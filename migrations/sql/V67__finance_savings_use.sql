-- Using the money of a savings goal. A goal that has been spent, moved to another account or used to pay a debt is
-- told so by an entry linked to what used it; the ledger stays the only place where money moves.
--   use    releases (like a withdrawal) what an expense, a transfer or a debt payment took out of the account
--   unuse  gives it back when that expense, transfer or payment is voided
--   closing: the withdrawal made when the goal is marked as used, for the part that was not used
-- The log stays immutable (the trigger of V63 is untouched): a correction is an opposite entry.
ALTER TABLE finance_savings_entries DROP CONSTRAINT finance_savings_entries_kind_check;
ALTER TABLE finance_savings_entries ADD CONSTRAINT finance_savings_entries_kind_check
    CHECK (kind IN ('contribution', 'withdrawal', 'use', 'unuse'));

ALTER TABLE finance_savings_entries ADD COLUMN transaction_id  uuid REFERENCES finance_transactions (id);
ALTER TABLE finance_savings_entries ADD COLUMN debt_payment_id uuid REFERENCES finance_debt_payments (id);
ALTER TABLE finance_savings_entries ADD COLUMN closing boolean NOT NULL DEFAULT false;
-- a use / unuse has exactly one source; no other entry has one
ALTER TABLE finance_savings_entries ADD CONSTRAINT finance_savings_entries_source_check CHECK (
    CASE WHEN kind IN ('use', 'unuse') THEN (transaction_id IS NULL) <> (debt_payment_id IS NULL)
         ELSE transaction_id IS NULL AND debt_payment_id IS NULL END);
ALTER TABLE finance_savings_entries ADD CONSTRAINT finance_savings_entries_closing_check CHECK (NOT closing OR kind = 'withdrawal');
CREATE INDEX finance_savings_entries_tx_idx ON finance_savings_entries (transaction_id) WHERE transaction_id IS NOT NULL;
CREATE INDEX finance_savings_entries_payment_idx ON finance_savings_entries (debt_payment_id) WHERE debt_payment_id IS NOT NULL;

-- the goal is used: its purpose is done (set by the one who confirms it; cleared by Reopen or when what used it is voided)
ALTER TABLE finance_savings_goals ADD COLUMN used_at timestamptz;
