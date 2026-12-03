-- Line items of a bill and of a recurring template (water, parking, management fee...). An item is a part of the amount a
-- bill started with, not a constraint on it: billing_bills.amount_minor stays the ledger result after the adjustments, and
-- only an adjustment moves it. A bill or template with no items keeps the single amount and the single category.
-- amount_minor is stored (unit * quantity) so that SQL and reports can use it; the currency comes from the parent.
CREATE TABLE billing_bill_items (
    id                  uuid   PRIMARY KEY DEFAULT gen_random_uuid(),
    bill_id             uuid   NOT NULL REFERENCES billing_bills (id) ON DELETE CASCADE,
    workspace_id        uuid   NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    position            int    NOT NULL CHECK (position >= 0),
    name                text   NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200),
    unit_amount_minor   bigint NOT NULL CHECK (unit_amount_minor > 0),
    quantity            int    NOT NULL DEFAULT 1 CHECK (quantity BETWEEN 1 AND 1000),
    amount_minor        bigint NOT NULL CHECK (amount_minor = unit_amount_minor * quantity),
    finance_category_id uuid,
    UNIQUE (bill_id, position)
);

CREATE TABLE billing_template_items (
    id                  uuid   PRIMARY KEY DEFAULT gen_random_uuid(),
    template_id         uuid   NOT NULL REFERENCES billing_templates (id) ON DELETE CASCADE,
    workspace_id        uuid   NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    position            int    NOT NULL CHECK (position >= 0),
    name                text   NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200),
    unit_amount_minor   bigint NOT NULL CHECK (unit_amount_minor > 0),
    quantity            int    NOT NULL DEFAULT 1 CHECK (quantity BETWEEN 1 AND 1000),
    amount_minor        bigint NOT NULL CHECK (amount_minor = unit_amount_minor * quantity),
    finance_category_id uuid,
    UNIQUE (template_id, position)
);
