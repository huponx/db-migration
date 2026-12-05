-- The day of the month the statement of a credit card closes, and how many days the bank closes it earlier (negative) or
-- later (positive) than that day. Only a card with a payment due day has them: the store checks it.
ALTER TABLE finance_accounts
    ADD COLUMN statement_day smallint CHECK (statement_day BETWEEN 1 AND 31),
    ADD COLUMN statement_offset_days smallint NOT NULL DEFAULT 0 CHECK (statement_offset_days BETWEEN -7 AND 7);
