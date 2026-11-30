-- The interest / fee transaction of a debt payment no longer carries an English note ("debt payment: <counterparty>"):
-- the API tells the payment and the counterparty (Transaction.debt_payment_id, debt_counterparty) and the client writes
-- the text in its language.
UPDATE finance_transactions SET note = '' WHERE debt_payment_id IS NOT NULL AND note LIKE 'debt payment: %';
