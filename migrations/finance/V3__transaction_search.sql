-- Search of the transaction list (ListTransactions `query`): a word in the note of a transaction or of a split, or an
-- amount. `ILIKE '%word%'` cannot use a btree; a trigram index finds the rows of a word of 3 letters or more without
-- reading the whole workspace.
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE INDEX finance_transactions_note_trgm_idx ON finance_transactions USING gin (note gin_trgm_ops);

-- most splits have no note of their own: only the ones that have are indexed
CREATE INDEX finance_transaction_splits_note_trgm_idx ON finance_transaction_splits USING gin (note gin_trgm_ops) WHERE note <> '';

-- the amount that was typed, within the workspace
CREATE INDEX finance_transactions_amount_idx ON finance_transactions USING btree (workspace_id, amount_minor);
