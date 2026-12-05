-- Reset of a personal workspace (workspace service -> finance, billing, integration): each service deletes the rows it
-- keeps in the workspace, the workspace itself stays.
--
-- Finance guards three tables against DELETE (the ledger and the savings entries are immutable, a budget rule that
-- covered a past month is history). A reset is one more exception, besides the cascade of a deleted workspace: the
-- DELETE is allowed while the setting finance.reset_workspace holds the id of the workspace of the row. The service
-- sets it with SET LOCAL in the transaction of the reset, so it dies with the transaction and covers one workspace.
CREATE OR REPLACE FUNCTION finance_ledger_immutable() RETURNS trigger AS $$
DECLARE
    moved finance_ledger_entries%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
        RETURN OLD;
    END IF;
    -- The reset of a personal workspace.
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
    -- a DELETE is allowed for the cascade of deleting a whole workspace and for the reset of one
    IF TG_OP = 'DELETE' AND (NOT EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id)
                             OR current_setting('finance.reset_workspace', true) = OLD.workspace_id::text) THEN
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
    -- DELETE: the reset of a personal workspace may delete any rule.
    IF current_setting('finance.reset_workspace', true) = OLD.workspace_id::text THEN
        RETURN OLD;
    END IF;
    -- A rule that already covered a past month is history. The cascade of a deleted workspace is allowed.
    IF OLD.effective_from < date_trunc('month', COALESCE(NULLIF(current_setting('finance.today', true), '')::date, now()::date))::date
       AND EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
        RAISE EXCEPTION 'a budget rule that covered a past month cannot be deleted' USING ERRCODE = '23514';
    END IF;
    RETURN OLD;
END;
$$ LANGUAGE plpgsql;

-- Service roles of the workspace service client (the permissions are registered by each service at start).
INSERT INTO identity_roles (name, description) VALUES
    ('finance_workspace_resetter', 'A service client that deletes the finance data of a personal workspace (workspace)'),
    ('billing_workspace_resetter', 'A service client that deletes the billing data of a personal workspace (workspace)'),
    ('integration_workspace_resetter', 'A service client that deletes the integration data of a personal workspace (workspace)')
ON CONFLICT DO NOTHING;
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('finance_workspace_resetter', 'finance:workspace:reset'),
    ('billing_workspace_resetter', 'billing:workspace:reset'),
    ('integration_workspace_resetter', 'integration:workspace:reset')
ON CONFLICT DO NOTHING;
