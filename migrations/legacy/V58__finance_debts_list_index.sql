-- The list of debts is newest first by the day it was opened, then by the time it was entered, then by id (a day has no
-- time): the index has the same order, so a page is read from it and not sorted.
DROP INDEX IF EXISTS finance_debts_workspace_idx;
CREATE INDEX finance_debts_workspace_idx ON finance_debts (workspace_id, opened_on DESC, created_at DESC, id DESC);
