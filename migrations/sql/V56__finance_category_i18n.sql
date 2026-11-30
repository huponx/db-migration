-- Categories every workspace starts with get a stable key; the name stays as the default and the fallback.
ALTER TABLE finance_categories ADD COLUMN system_key text;
CREATE UNIQUE INDEX finance_categories_system_key_idx ON finance_categories (workspace_id, system_key) WHERE system_key IS NOT NULL;

UPDATE finance_categories c SET system_key = d.key
FROM (VALUES
    ('expense', 'Food', 'food'), ('expense', 'Transport', 'transport'), ('expense', 'Home', 'home'),
    ('expense', 'Bills', 'bills'), ('expense', 'Health', 'health'), ('expense', 'Education', 'education'),
    ('expense', 'Fun', 'fun'), ('expense', 'Transfer fee', 'transfer_fee'), ('expense', 'Loan interest', 'loan_interest'),
    ('expense', 'Loan fee', 'loan_fee'), ('expense', 'Other', 'other'),
    ('income', 'Salary', 'salary'), ('income', 'Interest received', 'interest_received'),
    ('income', 'Fees received', 'fees_received'), ('income', 'Other income', 'other_income')
) AS d (kind, name, key)
WHERE c.kind = d.kind AND c.name = d.name AND c.system_key IS NULL;

-- Optional names per language, written by users. No rows are seeded.
CREATE TABLE finance_category_names (
    category_id uuid NOT NULL REFERENCES finance_categories (id) ON DELETE CASCADE,
    locale      text NOT NULL CHECK (locale ~ '^[a-z]{2}$'),
    name        text NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    PRIMARY KEY (category_id, locale)
);
