-- The guard of the budget rules (V54) decides "a past month" by the clock of the database. The tests of the service run on
-- a fixed date of their own, so the guard takes the date from the setting finance.today when a connection has one (the tests
-- set it for their pool); nothing sets it in production, where the clock of the database decides as before.
CREATE OR REPLACE FUNCTION finance_budget_rules_guard() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'UPDATE' THEN
        IF (NEW.id, NEW.workspace_id, NEW.category_id, NEW.amount_minor, NEW.effective_from, NEW.created_by)
            IS DISTINCT FROM (OLD.id, OLD.workspace_id, OLD.category_id, OLD.amount_minor, OLD.effective_from, OLD.created_by) THEN
            RAISE EXCEPTION 'a budget rule changes only its effective_to' USING ERRCODE = '23514';
        END IF;
        RETURN NEW;
    END IF;
    -- DELETE: a rule that already covered a past month is history. The cascade of a deleted workspace is allowed.
    IF OLD.effective_from < date_trunc('month', COALESCE(NULLIF(current_setting('finance.today', true), '')::date, now()::date))::date
       AND EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
        RAISE EXCEPTION 'a budget rule that covered a past month cannot be deleted' USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
END;
$$ LANGUAGE plpgsql;
