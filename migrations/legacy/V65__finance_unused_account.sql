-- An account that was never used may be deleted, or change class (card <-> asset), even though it carries its opening
-- balance entry. Ledger entries stay immutable, with one more exception (besides the cascade of a deleted workspace and
-- the account move of V59): the OPENING BALANCE entry may be deleted while the setting finance.account_unused is 'on'.
-- The service sets it with set_config(..., true), so it dies with the transaction, and only after it has checked that
-- the account has nothing but that entry. Every other UPDATE or DELETE is still refused.
CREATE OR REPLACE FUNCTION finance_ledger_immutable() RETURNS trigger AS $$
DECLARE
    moved finance_ledger_entries%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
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
