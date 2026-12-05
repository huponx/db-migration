-- The guards of the ledger, the savings entries and the budget rules no longer read workspace_workspaces (a table of
-- the workspace service; finance gets its own database). Until now a DELETE was allowed "when the workspace row is
-- gone", i.e. in the cascade of a deleted workspace. The cascade is gone with the foreign keys (V93): the finance
-- service deletes the data of a workspace itself, in a transaction that sets finance.reset_workspace to the id of the
-- workspace (SET LOCAL, like the reset of a personal workspace, V92), and the workspace service asks it to do so
-- before it deletes the workspace row.
CREATE OR REPLACE FUNCTION finance_ledger_immutable() RETURNS trigger AS $$
DECLARE
    moved finance_ledger_entries%ROWTYPE;
BEGIN
    -- The reset or the delete of a workspace.
    IF TG_OP = 'DELETE' AND current_setting('finance.reset_workspace', true) = OLD.workspace_id::text THEN
        RETURN OLD;
    END IF;
    -- The opening balance of an account that was never used.
    IF TG_OP = 'DELETE' AND OLD.entry_type = 'opening_balance' AND current_setting('finance.account_unused', true) = 'on' THEN
        RETURN OLD;
    END IF;
    -- A move of an account changes the workspace of its entries, nothing else of them.
    IF TG_OP = 'UPDATE' AND current_setting('finance.account_move', true) = 'on' THEN
        moved := NEW;
        moved.workspace_id := OLD.workspace_id;
        IF moved IS NOT DISTINCT FROM OLD THEN
            RETURN NEW;
        END IF;
    END IF;
    RAISE EXCEPTION 'ledger entries are immutable (%)', TG_OP USING ERRCODE = '23514';
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION finance_savings_entries_immutable() RETURNS trigger AS $$
BEGIN
    -- a DELETE is allowed for the reset or the delete of a whole workspace
    IF TG_OP = 'DELETE' AND current_setting('finance.reset_workspace', true) = OLD.workspace_id::text THEN
        RETURN OLD;
    END IF;
    RAISE EXCEPTION 'savings entries are immutable (%)', TG_OP USING ERRCODE = '23514';
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION finance_budget_rules_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF (NEW.id, NEW.workspace_id, NEW.category_id, NEW.amount_minor, NEW.effective_from, NEW.created_by)
            IS DISTINCT FROM (OLD.id, OLD.workspace_id, OLD.category_id, OLD.amount_minor, OLD.effective_from, OLD.created_by) THEN
            RAISE EXCEPTION 'a budget rule changes only its effective_to' USING ERRCODE = '23514';
        END IF;
        RETURN NEW;
    END IF;
    -- DELETE: the reset or the delete of a workspace may delete any rule.
    IF current_setting('finance.reset_workspace', true) = OLD.workspace_id::text THEN
        RETURN OLD;
    END IF;
    -- A rule that already covered a past month is history.
    IF OLD.effective_from < date_trunc('month', COALESCE(NULLIF(current_setting('finance.today', true), '')::date, now()::date))::date THEN
        RAISE EXCEPTION 'a budget rule that covered a past month cannot be deleted' USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
END;
$$ LANGUAGE plpgsql;
