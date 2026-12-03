-- A transaction can carry the record of another service it is the money of (a bill payment): finance_transaction_sources
-- keeps the link (immutable type and id; `active` follows void and undo) and finance_transaction_events says what
-- happened to those transactions so that the other service can follow a void or an undo made in Finance. The hot
-- table finance_transactions is not touched.
INSERT INTO identity_roles (name, description) VALUES
    ('finance_event_reader', 'A service client that follows the events of the transactions that have a source (billing)')
ON CONFLICT DO NOTHING;
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('finance_event_reader', 'finance:event:read')
ON CONFLICT DO NOTHING;

CREATE TABLE finance_transaction_sources (
    transaction_id uuid        PRIMARY KEY REFERENCES finance_transactions (id) ON DELETE CASCADE,
    workspace_id   uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    source_type    text        NOT NULL CHECK (source_type ~ '^[A-Z][A-Z_]{1,31}$'),
    source_id      uuid        NOT NULL,
    active         boolean     NOT NULL DEFAULT true,
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX finance_transaction_sources_active_idx
    ON finance_transaction_sources (workspace_id, source_type, source_id) WHERE active;
CREATE INDEX finance_transaction_sources_lookup_idx ON finance_transaction_sources (source_type, source_id);

CREATE TABLE finance_transaction_events (
    id             bigserial   PRIMARY KEY,
    workspace_id   uuid        NOT NULL,
    transaction_id uuid        NOT NULL,
    kind           text        NOT NULL CHECK (kind IN ('created', 'voided', 'restored')),
    source_type    text        NOT NULL,
    source_id      uuid        NOT NULL,
    snapshot       jsonb       NOT NULL,
    created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX finance_transaction_events_created_idx ON finance_transaction_events (created_at);

-- The highest id ever issued, kept apart so that min/max_available_id never go back when the table is purged.
CREATE TABLE finance_transaction_event_counter (
    id      boolean PRIMARY KEY DEFAULT true CHECK (id),
    last_id bigint  NOT NULL DEFAULT 0
);
INSERT INTO finance_transaction_event_counter (id, last_id) VALUES (true, 0) ON CONFLICT DO NOTHING;
