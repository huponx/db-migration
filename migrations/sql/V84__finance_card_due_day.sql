-- The day of the month a credit card payment is due, and whether a due date on a day off moves to the next working day.
-- Only a card (class = 'liability') has them: the store checks it.
ALTER TABLE finance_accounts
    ADD COLUMN payment_due_day smallint CHECK (payment_due_day BETWEEN 1 AND 31),
    ADD COLUMN payment_due_next_business_day boolean NOT NULL DEFAULT false;
