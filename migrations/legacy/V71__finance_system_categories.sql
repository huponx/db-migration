-- System categories shared by every workspace. Until now each workspace had its own copy of the default categories;
-- from here a system category is ONE row (workspace_id NULL, system_key set) that every workspace uses, kept by an
-- administrator. A workspace can only hide it (finance_workspace_hidden_categories) and give it names per language
-- (finance_category_names with a workspace_id). The copies are moved to the shared rows by V72.
ALTER TABLE finance_categories ALTER COLUMN workspace_id DROP NOT NULL;
ALTER TABLE finance_categories ADD COLUMN position  integer NOT NULL DEFAULT 0;
-- the server finds a protected one by its key (transfer fee, loan interest...): it cannot be retired or change kind
ALTER TABLE finance_categories ADD COLUMN protected boolean NOT NULL DEFAULT false;
ALTER TABLE finance_categories ADD CONSTRAINT finance_categories_scope_check CHECK (workspace_id IS NOT NULL OR system_key IS NOT NULL);
ALTER TABLE finance_categories ADD CONSTRAINT finance_categories_key_check CHECK (system_key IS NULL OR system_key ~ '^[a-z][a-z0-9_]{1,31}$');
-- the unique indexes of the workspaces do not see a NULL workspace: the shared rows have their own
CREATE UNIQUE INDEX finance_categories_shared_key_idx ON finance_categories (system_key) WHERE workspace_id IS NULL;
CREATE UNIQUE INDEX finance_categories_shared_name_idx ON finance_categories (kind, lower(name)) WHERE workspace_id IS NULL;

-- a workspace that does not want a system category in its pickers (instead of the archived copy it had)
CREATE TABLE finance_workspace_hidden_categories (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    category_id  uuid        NOT NULL REFERENCES finance_categories (id) ON DELETE CASCADE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (workspace_id, category_id)
);

-- names per language: workspace_id NULL = the names of the category itself (a workspace's own category, or the names the
-- administrator gave a system category); a workspace_id = the names that workspace gave a system category
ALTER TABLE finance_category_names ADD COLUMN workspace_id uuid REFERENCES workspace_workspaces (id) ON DELETE CASCADE;
ALTER TABLE finance_category_names DROP CONSTRAINT finance_category_names_pkey;
CREATE UNIQUE INDEX finance_category_names_own_idx ON finance_category_names (category_id, locale) WHERE workspace_id IS NULL;
CREATE UNIQUE INDEX finance_category_names_ws_idx ON finance_category_names (category_id, locale, workspace_id) WHERE workspace_id IS NOT NULL;

-- The composite foreign key (category, workspace, kind) cannot point at a shared row (its workspace is NULL). The split
-- keeps a plain foreign key and a trigger that keeps the rule: the category is of the workspace of the transaction or
-- shared, and of the kind of the split.
DO $$
DECLARE name text;
BEGIN
    FOR name IN SELECT conname FROM pg_constraint
        WHERE conrelid = 'finance_transaction_splits'::regclass AND confrelid = 'finance_categories'::regclass AND contype = 'f' LOOP
        EXECUTE format('ALTER TABLE finance_transaction_splits DROP CONSTRAINT %I', name);
    END LOOP;
END $$;
ALTER TABLE finance_transaction_splits ADD CONSTRAINT finance_transaction_splits_category_fkey FOREIGN KEY (category_id) REFERENCES finance_categories (id);

CREATE FUNCTION finance_check_split_category() RETURNS trigger AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM finance_categories c
        WHERE c.id = NEW.category_id AND (c.workspace_id = NEW.workspace_id OR c.workspace_id IS NULL)
          AND c.kind = CASE WHEN NEW.transaction_type = 'income' THEN 'income' ELSE 'expense' END
    ) THEN
        RAISE EXCEPTION 'the category of a split belongs to the workspace of its transaction or is shared, and has the kind of the split'
            USING ERRCODE = '23503';
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;
CREATE TRIGGER finance_splits_category_check BEFORE INSERT OR UPDATE OF category_id, workspace_id, transaction_type ON finance_transaction_splits
    FOR EACH ROW EXECUTE FUNCTION finance_check_split_category();

-- The system categories (what every workspace started with). The administrator keeps this list from here on.
INSERT INTO finance_categories (workspace_id, kind, name, system_key, position, protected) VALUES
    (NULL, 'expense', 'Food', 'food', 10, false), (NULL, 'expense', 'Transport', 'transport', 20, false),
    (NULL, 'expense', 'Home', 'home', 30, false), (NULL, 'expense', 'Bills', 'bills', 40, false),
    (NULL, 'expense', 'Health', 'health', 50, false), (NULL, 'expense', 'Education', 'education', 60, false),
    (NULL, 'expense', 'Fun', 'fun', 70, false), (NULL, 'expense', 'Transfer fee', 'transfer_fee', 80, true),
    (NULL, 'expense', 'Loan interest', 'loan_interest', 90, true), (NULL, 'expense', 'Loan fee', 'loan_fee', 100, true),
    (NULL, 'expense', 'Other', 'other', 110, false),
    (NULL, 'income', 'Salary', 'salary', 10, false), (NULL, 'income', 'Interest received', 'interest_received', 20, true),
    (NULL, 'income', 'Fees received', 'fees_received', 30, true), (NULL, 'income', 'Other income', 'other_income', 40, false);

INSERT INTO finance_category_names (category_id, locale, name)
SELECT c.id, n.locale, n.name FROM finance_categories c JOIN (VALUES
    ('en', 'food', 'Food'), ('en', 'transport', 'Transport'), ('en', 'home', 'Home'), ('en', 'bills', 'Bills'), ('en', 'health', 'Health'),
    ('en', 'education', 'Education'), ('en', 'fun', 'Fun'), ('en', 'transfer_fee', 'Transfer fee'), ('en', 'loan_interest', 'Loan interest'),
    ('en', 'loan_fee', 'Loan fee'), ('en', 'other', 'Other'), ('en', 'salary', 'Salary'), ('en', 'interest_received', 'Interest received'),
    ('en', 'fees_received', 'Fees received'), ('en', 'other_income', 'Other income'),
    ('vi', 'food', 'Ăn uống'), ('vi', 'transport', 'Di chuyển'), ('vi', 'home', 'Nhà cửa'), ('vi', 'bills', 'Hóa đơn'), ('vi', 'health', 'Sức khỏe'),
    ('vi', 'education', 'Giáo dục'), ('vi', 'fun', 'Giải trí'), ('vi', 'transfer_fee', 'Phí chuyển khoản'), ('vi', 'loan_interest', 'Lãi vay'),
    ('vi', 'loan_fee', 'Phí vay'), ('vi', 'other', 'Khác'), ('vi', 'salary', 'Lương'), ('vi', 'interest_received', 'Lãi nhận được'),
    ('vi', 'fees_received', 'Phí nhận được'), ('vi', 'other_income', 'Thu nhập khác')
) AS n (locale, key, name) ON n.key = c.system_key
WHERE c.workspace_id IS NULL;

-- The permission finance:system:write is registered by the service at its start; an admin holding "*" has it already.
