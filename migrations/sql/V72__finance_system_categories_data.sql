-- Moves the data of every workspace from its own copies of the system categories to the shared rows of V71, in one
-- transaction. A copy that was never changed (the name, the icon and the colour of the default) is replaced by the shared
-- row everywhere it is used: splits, budget rules, the categories of debt payments, the quick-add habits; an archived copy
-- becomes a hidden shared category of that workspace, and the names per language of the copy become the names the workspace
-- gave the shared one. A copy whose name, icon or colour was changed is NOT merged (nothing the user did is lost): it
-- becomes an ordinary category of the workspace, with its id and its history, and the shared category it came from is
-- hidden in that workspace so the user does not see the same category twice (not a protected one: the server needs it).
-- The amounts per category do not change: only the id of the category does.

-- the guard of the budget rules allows a rule to change only its end; this migration changes its category
ALTER TABLE finance_budget_rules DISABLE TRIGGER finance_budget_rules_guard;

CREATE TEMP TABLE finance_copy_map ON COMMIT DROP AS
SELECT w.id AS copy_id, w.workspace_id, s.id AS shared_id, (w.archived_at IS NOT NULL) AS archived
FROM finance_categories w
JOIN finance_categories s ON s.workspace_id IS NULL AND s.system_key = w.system_key AND s.kind = w.kind
WHERE w.workspace_id IS NOT NULL AND w.system_key IS NOT NULL
  AND w.name = s.name AND w.icon = s.icon AND w.colour = s.colour;

CREATE TEMP TABLE finance_copy_before ON COMMIT DROP AS
SELECT
    (SELECT count(*) FROM finance_transaction_splits) AS splits,
    (SELECT coalesce(sum(amount_minor), 0) FROM finance_transaction_splits) AS split_sum,
    (SELECT count(*) FROM finance_budget_rules) AS rules,
    (SELECT count(*) FROM finance_debt_payments) AS payments;

UPDATE finance_transaction_splits sp SET category_id = m.shared_id FROM finance_copy_map m WHERE sp.category_id = m.copy_id;
UPDATE finance_budget_rules r SET category_id = m.shared_id FROM finance_copy_map m WHERE r.category_id = m.copy_id;
UPDATE finance_debt_payments p SET interest_category_id = m.shared_id FROM finance_copy_map m WHERE p.interest_category_id = m.copy_id;
UPDATE finance_debt_payments p SET fee_category_id = m.shared_id FROM finance_copy_map m WHERE p.fee_category_id = m.copy_id;
UPDATE finance_user_usage u SET subject_id = m.shared_id FROM finance_copy_map m WHERE u.kind = 'category' AND u.subject_id = m.copy_id;

-- an archived copy: the workspace hides the shared category
INSERT INTO finance_workspace_hidden_categories (workspace_id, category_id)
SELECT workspace_id, shared_id FROM finance_copy_map WHERE archived ON CONFLICT DO NOTHING;

-- the names per language of a copy: the names this workspace gave the shared category
UPDATE finance_category_names n SET category_id = m.shared_id, workspace_id = m.workspace_id
FROM finance_copy_map m WHERE n.category_id = m.copy_id AND n.workspace_id IS NULL;

-- a copy that was changed stays, as an ordinary category; the shared one it came from is hidden there (not a protected one)
INSERT INTO finance_workspace_hidden_categories (workspace_id, category_id)
SELECT w.workspace_id, s.id
FROM finance_categories w
JOIN finance_categories s ON s.workspace_id IS NULL AND s.system_key = w.system_key AND s.kind = w.kind AND NOT s.protected
WHERE w.workspace_id IS NOT NULL AND w.system_key IS NOT NULL AND w.id NOT IN (SELECT copy_id FROM finance_copy_map)
ON CONFLICT DO NOTHING;
UPDATE finance_categories SET system_key = NULL
WHERE workspace_id IS NOT NULL AND system_key IS NOT NULL AND id NOT IN (SELECT copy_id FROM finance_copy_map);

-- the merged copies go; a reference that was missed makes the foreign keys refuse, so nothing is left dangling
DELETE FROM finance_categories WHERE id IN (SELECT copy_id FROM finance_copy_map);

ALTER TABLE finance_budget_rules ENABLE TRIGGER finance_budget_rules_guard;

DO $$
DECLARE b finance_copy_before%ROWTYPE;
BEGIN
    SELECT * INTO b FROM finance_copy_before;
    IF EXISTS (SELECT 1 FROM finance_categories WHERE workspace_id IS NOT NULL AND system_key IS NOT NULL) THEN
        RAISE EXCEPTION 'a workspace still has a copy of a system category';
    END IF;
    IF (SELECT count(*) FROM finance_transaction_splits) <> b.splits
        OR (SELECT coalesce(sum(amount_minor), 0) FROM finance_transaction_splits) <> b.split_sum
        OR (SELECT count(*) FROM finance_budget_rules) <> b.rules
        OR (SELECT count(*) FROM finance_debt_payments) <> b.payments THEN
        RAISE EXCEPTION 'the move of the system categories changed the number or the amount of what uses them';
    END IF;
    IF EXISTS (SELECT 1 FROM finance_debt_payments p WHERE p.interest_category_id IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM finance_categories c WHERE c.id = p.interest_category_id)) THEN
        RAISE EXCEPTION 'a debt payment points at a category that does not exist';
    END IF;
    IF EXISTS (SELECT 1 FROM finance_debt_payments p WHERE p.fee_category_id IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM finance_categories c WHERE c.id = p.fee_category_id)) THEN
        RAISE EXCEPTION 'a debt payment points at a category that does not exist';
    END IF;
END $$;
