-- The principal of a debt that existed before the app and was already paid (or collected) back then. It is shown only
-- (progress, history): it is neither in the ledger nor in the outstanding amount, which stays principal_minor (what
-- remained when the debt was entered) minus the payments made in the app. The original principal is
-- principal_minor + paid_before_minor.
ALTER TABLE finance_debts ADD COLUMN paid_before_minor bigint NOT NULL DEFAULT 0
    CHECK (paid_before_minor >= 0 AND (paid_before_minor = 0 OR existing));
