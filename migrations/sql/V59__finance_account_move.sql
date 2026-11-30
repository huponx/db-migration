-- Moving accounts between workspaces (finance/README.md, "Moving accounts"). A move rewrites workspace_id on an
-- account and on every row that belongs to it, in ONE transaction. Two protections have to give way, and only for
-- that transaction:
--
-- 1. The composite foreign keys (x_id, workspace_id) -> (id, workspace_id) between finance_* tables become
--    DEFERRABLE INITIALLY IMMEDIATE: every normal write is checked at once as before; the move says
--    SET CONSTRAINTS ALL DEFERRED and the keys are checked at commit, when every table has moved.
-- 2. Ledger entries stay immutable, with one exception: inside a move (the setting finance.account_move is 'on',
--    set with set_config(..., true) so it dies with the transaction) the workspace_id of an entry may change and
--    nothing else.
DO $$
DECLARE
    fk record;
BEGIN
    FOR fk IN
        SELECT c.conrelid::regclass AS tbl, c.conname
        FROM pg_constraint c
        JOIN pg_class child ON child.oid = c.conrelid
        JOIN pg_class parent ON parent.oid = c.confrelid
        WHERE c.contype = 'f'
          AND c.connamespace = current_schema()::regnamespace
          AND child.relname LIKE 'finance\_%'
          AND parent.relname LIKE 'finance\_%'
          AND EXISTS (SELECT 1 FROM pg_attribute a
                      WHERE a.attrelid = c.conrelid AND a.attnum = ANY (c.conkey) AND a.attname = 'workspace_id')
    LOOP
        EXECUTE format('ALTER TABLE %s ALTER CONSTRAINT %I DEFERRABLE INITIALLY IMMEDIATE', fk.tbl, fk.conname);
    END LOOP;
END
$$;

CREATE OR REPLACE FUNCTION finance_ledger_immutable() RETURNS trigger AS $$
DECLARE
    moved finance_ledger_entries%ROWTYPE;
BEGIN
    IF TG_OP = 'DELETE' AND NOT EXISTS (SELECT 1 FROM workspace_workspaces WHERE id = OLD.workspace_id) THEN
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
