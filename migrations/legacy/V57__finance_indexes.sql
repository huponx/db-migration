-- Indexes for the queries of finance, measured with EXPLAIN ANALYZE on 20 workspaces x 20000 transactions (400k
-- transactions, 420k ledger entries).

-- The list of transactions is newest first by day, then by the time it was entered, then by id (a day has no time): the index
-- has the same order, so a page is read from it and not sorted.
DROP INDEX IF EXISTS finance_transactions_list_idx;
CREATE INDEX finance_transactions_list_idx ON finance_transactions (workspace_id, occurred_on DESC, created_at DESC, id DESC);

-- The history of an account: the same order with posted_at.
DROP INDEX IF EXISTS finance_ledger_account_idx;
CREATE INDEX finance_ledger_account_idx ON finance_ledger_entries (account_id, occurred_on DESC, posted_at DESC, id DESC);

-- "Was this entry reversed": asked for every entry of a page of the history. Without it each entry scanned the whole table
-- (the history of an account took 3 s with 420k entries, 0.2 ms with this index).
CREATE INDEX IF NOT EXISTS finance_ledger_reverses_idx ON finance_ledger_entries (reverses_entry_id) WHERE reverses_entry_id IS NOT NULL;

-- Is an account used (before it is deleted)? It looks at every column of a transaction that holds an account; only account_id
-- had an index. Partial: only transfers have these.
CREATE INDEX IF NOT EXISTS finance_transactions_from_account_idx ON finance_transactions (from_account_id) WHERE from_account_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS finance_transactions_to_account_idx ON finance_transactions (to_account_id) WHERE to_account_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS finance_transactions_fee_account_idx ON finance_transactions (fee_account_id) WHERE fee_account_id IS NOT NULL;
