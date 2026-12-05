-- Billing: bills (money to pay and to collect), the recurring templates that generate them, payments (linked to a
-- Finance transaction by source, never by foreign key), adjustments of the amount owed and the saga of a payment.
-- The permissions are registered by the service at its start; the member role holds them for the apps that ask on
-- behalf of a user. `billing:member:read` stays with the service role of the workspace service.
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('member', 'billing:bill:read'),
    ('member', 'billing:bill:write'),
    ('member', 'billing:template:write')
ON CONFLICT DO NOTHING;

INSERT INTO identity_roles (name, description) VALUES
    ('billing_member_reader', 'A service client that asks how many bills a member owns (the workspace service)')
ON CONFLICT DO NOTHING;
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('billing_member_reader', 'billing:member:read')
ON CONFLICT DO NOTHING;

CREATE TABLE billing_workspace_settings (
    workspace_id uuid        PRIMARY KEY REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    timezone     text        NOT NULL DEFAULT 'Asia/Ho_Chi_Minh' CHECK (char_length(timezone) BETWEEN 1 AND 64),
    updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE billing_templates (
    id                     uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id           uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    direction              text        NOT NULL CHECK (direction IN ('payable', 'receivable')),
    name                   text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200),
    note                   text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 1000),
    finance_category_id    uuid,
    counterparty           text        NOT NULL DEFAULT '' CHECK (char_length(counterparty) <= 200),
    visibility             text        NOT NULL DEFAULT 'shared' CHECK (visibility IN ('shared', 'personal')),
    owner_id               uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    assignee_id            uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    default_account_id     uuid,
    currency               text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    amount_minor           bigint      NOT NULL CHECK (amount_minor > 0),
    default_discount_kind  text        CHECK (default_discount_kind IN ('fixed', 'percent')),
    default_discount_value bigint      CHECK (default_discount_value > 0),
    unit                   text        NOT NULL CHECK (unit IN ('day', 'week', 'month', 'year')),
    every                  integer     NOT NULL CHECK (every >= 1),
    day_of_week            smallint    CHECK (day_of_week BETWEEN 0 AND 6),
    day_of_month           smallint    CHECK (day_of_month BETWEEN 1 AND 31),
    month                  smallint    CHECK (month BETWEEN 1 AND 12),
    anchor_on              date        NOT NULL,
    start_on               date        NOT NULL,
    end_on                 date,
    status                 text        NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paused', 'ended')),
    generated_through      date,
    resume_from            date,
    version                bigint      NOT NULL DEFAULT 1,
    created_by             uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at             timestamptz NOT NULL DEFAULT now(),
    updated_at             timestamptz NOT NULL DEFAULT now(),
    CHECK ((default_discount_kind IS NULL) = (default_discount_value IS NULL)),
    CHECK (visibility = 'shared' OR assignee_id = owner_id)
);
CREATE INDEX billing_templates_ws_idx ON billing_templates (workspace_id, status);
CREATE INDEX billing_templates_due_idx ON billing_templates (status) WHERE status = 'active';

CREATE TABLE billing_bills (
    id                  uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id        uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    template_id         uuid        REFERENCES billing_templates (id) ON DELETE SET NULL,
    period_on           date,
    direction           text        NOT NULL CHECK (direction IN ('payable', 'receivable')),
    name                text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 200),
    note                text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 1000),
    finance_category_id uuid,
    counterparty        text        NOT NULL DEFAULT '' CHECK (char_length(counterparty) <= 200),
    visibility          text        NOT NULL DEFAULT 'shared' CHECK (visibility IN ('shared', 'personal')),
    owner_id            uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    assignee_id         uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    currency            text        NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    expected_minor      bigint      NOT NULL CHECK (expected_minor >= 0),
    amount_minor        bigint      NOT NULL CHECK (amount_minor >= 0),
    issued_on           date        NOT NULL,
    due_on              date        NOT NULL,
    lifecycle           text        NOT NULL DEFAULT 'active' CHECK (lifecycle IN ('active', 'skipped', 'cancelled')),
    cancel_reason       text        NOT NULL DEFAULT '',
    -- a cache of the sum of the valid payments, always recomputed with SUM in the transaction that changes one
    paid_minor          bigint      NOT NULL DEFAULT 0 CHECK (paid_minor >= 0),
    version             bigint      NOT NULL DEFAULT 1,
    created_by          uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    UNIQUE (template_id, period_on),
    CHECK (visibility = 'shared' OR assignee_id = owner_id)
);
CREATE INDEX billing_bills_ws_due_idx ON billing_bills (workspace_id, due_on);
CREATE INDEX billing_bills_owner_idx ON billing_bills (workspace_id, owner_id);

CREATE TABLE billing_payment_operations (
    id                     uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id           uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    bill_id                uuid        NOT NULL REFERENCES billing_bills (id) ON DELETE RESTRICT,
    payment_id             uuid        NOT NULL UNIQUE,
    amount_minor           bigint      NOT NULL CHECK (amount_minor >= 0),
    paid_on                date        NOT NULL,
    method                 text        NOT NULL DEFAULT '',
    reference              text        NOT NULL DEFAULT '',
    account_id             uuid,
    discount_kind          text        CHECK (discount_kind IN ('fixed', 'percent')),
    discount_value         bigint,
    discount_minor         bigint      NOT NULL DEFAULT 0 CHECK (discount_minor >= 0),
    idempotency_key        uuid        NOT NULL,
    finance_idempotency_key uuid       NOT NULL,
    finance_transaction_id uuid,
    status                 text        NOT NULL DEFAULT 'PENDING'
        CHECK (status IN ('PENDING', 'FINANCE_POSTED', 'COMPLETED', 'FAILED', 'RECONCILIATION_REQUIRED')),
    error                  text        NOT NULL DEFAULT '',
    error_reason           text        NOT NULL DEFAULT '',
    created_by             uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at             timestamptz NOT NULL DEFAULT now(),
    updated_at             timestamptz NOT NULL DEFAULT now(),
    UNIQUE (workspace_id, created_by, idempotency_key)
);
CREATE INDEX billing_payment_operations_bill_idx ON billing_payment_operations (bill_id);
CREATE INDEX billing_payment_operations_open_idx ON billing_payment_operations (status, updated_at)
    WHERE status IN ('PENDING', 'FINANCE_POSTED', 'RECONCILIATION_REQUIRED');

CREATE TABLE billing_payments (
    id                     uuid        PRIMARY KEY,
    workspace_id           uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    bill_id                uuid        NOT NULL REFERENCES billing_bills (id) ON DELETE RESTRICT,
    operation_id           uuid        NOT NULL REFERENCES billing_payment_operations (id) ON DELETE RESTRICT,
    amount_minor           bigint      NOT NULL CHECK (amount_minor >= 0),
    discount_minor         bigint      NOT NULL DEFAULT 0 CHECK (discount_minor >= 0),
    paid_on                date        NOT NULL,
    method                 text        NOT NULL DEFAULT '',
    reference              text        NOT NULL DEFAULT '',
    account_id             uuid,
    finance_transaction_id uuid        UNIQUE,
    state                  text        NOT NULL DEFAULT 'valid' CHECK (state IN ('valid', 'voided')),
    void_reason            text        CHECK (void_reason IN ('user', 'finance_voided')),
    review_reason          text        CHECK (review_reason IN ('over_amount', 'currency_mismatch', 'account_mismatch',
        'amount_mismatch', 'source_mismatch', 'transaction_missing', 'discount_conflict')),
    created_by             uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at             timestamptz NOT NULL DEFAULT now(),
    updated_at             timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX billing_payments_bill_idx ON billing_payments (bill_id, state);
CREATE INDEX billing_payments_review_idx ON billing_payments (workspace_id) WHERE review_reason IS NOT NULL;

CREATE TABLE billing_adjustments (
    id                     uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id           uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    bill_id                uuid        NOT NULL REFERENCES billing_bills (id) ON DELETE RESTRICT,
    adjustment_type        text        NOT NULL CHECK (adjustment_type IN ('actual_billed', 'discount_percent',
        'discount_fixed', 'surcharge', 'waiver', 'correction', 'reversal')),
    payment_id             uuid        REFERENCES billing_payments (id) ON DELETE RESTRICT,
    reverses_adjustment_id uuid        UNIQUE REFERENCES billing_adjustments (id) ON DELETE RESTRICT,
    old_amount_minor       bigint      NOT NULL CHECK (old_amount_minor >= 0),
    new_amount_minor       bigint      NOT NULL CHECK (new_amount_minor >= 0),
    delta_minor            bigint      NOT NULL,
    origin                 text        NOT NULL CHECK (origin IN ('user', 'template_default', 'template_reprice', 'payment', 'system')),
    provisional            boolean     NOT NULL DEFAULT false,
    superseded_at          timestamptz,
    percent_bp             integer     CHECK (percent_bp BETWEEN 1 AND 9999),
    reason                 text        NOT NULL CHECK (char_length(reason) BETWEEN 1 AND 500),
    idempotency_key        uuid,
    created_by             uuid        REFERENCES identity_users (id) ON DELETE SET NULL,
    created_at             timestamptz NOT NULL DEFAULT now(),
    CHECK (delta_minor = new_amount_minor - old_amount_minor),
    CHECK ((adjustment_type = 'reversal') = (reverses_adjustment_id IS NOT NULL))
);
CREATE INDEX billing_adjustments_bill_idx ON billing_adjustments (bill_id, created_at);
CREATE UNIQUE INDEX billing_adjustments_key_idx ON billing_adjustments (workspace_id, created_by, idempotency_key)
    WHERE idempotency_key IS NOT NULL AND created_by IS NOT NULL;

CREATE TABLE billing_audit (
    id           bigserial   PRIMARY KEY,
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    bill_id      uuid,
    template_id  uuid,
    actor_id     uuid,
    -- a code, translated by the web app
    action       text        NOT NULL,
    detail       jsonb       NOT NULL DEFAULT '{}',
    created_at   timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX billing_audit_ws_idx ON billing_audit (workspace_id, id DESC);
CREATE INDEX billing_audit_bill_idx ON billing_audit (bill_id, id DESC);

CREATE TABLE billing_idempotency_keys (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    user_id      uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    key          uuid        NOT NULL,
    rpc          text        NOT NULL,
    request_hash bytea       NOT NULL,
    result       jsonb       NOT NULL DEFAULT '{}',
    created_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (workspace_id, user_id, key)
);
CREATE INDEX billing_idempotency_keys_created_idx ON billing_idempotency_keys (created_at);

CREATE TABLE billing_notification_log (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    key          text        NOT NULL,
    period       text        NOT NULL,
    sent_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (workspace_id, key, period)
);
CREATE INDEX billing_notification_log_sent_idx ON billing_notification_log (sent_at);

-- one row: the id of the last Finance event this service applied
CREATE TABLE billing_finance_cursor (
    id         boolean     PRIMARY KEY DEFAULT true CHECK (id),
    last_id    bigint      NOT NULL DEFAULT 0,
    updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO billing_finance_cursor (id, last_id) VALUES (true, 0) ON CONFLICT DO NOTHING;
