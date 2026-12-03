-- Integration: the accounts of the users at providers (electricity, water, internet...), pulled on a schedule into
-- normalized records that every app may read. The provider is data (its `spec`, edited by an administrator), the
-- credentials are sealed by the service (AES-256-GCM, the key is not in the database) and only the service reads them.
INSERT INTO identity_roles (name, description) VALUES
    ('integration_record_reader', 'A service client that follows the change log and reads the records of the connections that opted in (billing, a usage app)')
ON CONFLICT DO NOTHING;
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('integration_record_reader', 'integration:record:read'),
    -- a member links and syncs the accounts of the workspaces they belong to; an admin holding "*" has the others
    ('member', 'integration:connection:use')
ON CONFLICT DO NOTHING;

CREATE TABLE integration_providers (
    id           text        PRIMARY KEY CHECK (id ~ '^[a-z][a-z0-9_-]{1,31}$'),
    name         text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 100),
    enabled      boolean     NOT NULL DEFAULT false,
    spec         jsonb       NOT NULL,
    spec_version int         NOT NULL DEFAULT 1,
    -- the spec_version that passed a test with a real login; enabling needs it to equal spec_version
    tested_version int       NOT NULL DEFAULT 0,
    updated_by   uuid,
    created_at   timestamptz NOT NULL DEFAULT now(),
    updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE integration_provider_spec_history (
    provider_id  text        NOT NULL REFERENCES integration_providers (id) ON DELETE CASCADE,
    spec_version int         NOT NULL,
    spec         jsonb       NOT NULL,
    changed_by   uuid,
    changed_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (provider_id, spec_version)
);

CREATE TABLE integration_connections (
    id                uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id      uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    owner_id          uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    provider_id       text        NOT NULL REFERENCES integration_providers (id) ON DELETE RESTRICT,
    label             text        NOT NULL DEFAULT '' CHECK (char_length(label) <= 100),
    -- the non-secret fields of the provider form (customer code...)
    params            jsonb       NOT NULL DEFAULT '{}',
    credentials_sealed bytea,
    key_id            text        NOT NULL DEFAULT '',
    consumers         text[]      NOT NULL DEFAULT '{}',
    consumer_settings jsonb       NOT NULL DEFAULT '{}',
    status            text        NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'paused', 'error', 'action_required')),
    fail_count        int         NOT NULL DEFAULT 0,
    fail_day          date,
    fail_day_count    int         NOT NULL DEFAULT 0,
    last_ok_at        timestamptz,
    last_sync_at      timestamptz,
    last_error_reason text        NOT NULL DEFAULT '',
    last_manual_sync_at timestamptz,
    created_at        timestamptz NOT NULL DEFAULT now(),
    updated_at        timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX integration_connections_ws_idx ON integration_connections (workspace_id);

-- one row per (connection, dataset): when it is due; lease_until keeps two workers off the same row
CREATE TABLE integration_sync_state (
    connection_id uuid        NOT NULL REFERENCES integration_connections (id) ON DELETE CASCADE,
    dataset       text        NOT NULL,
    next_sync_at  timestamptz NOT NULL DEFAULT now(),
    cursor        jsonb       NOT NULL DEFAULT '{}',
    lease_until   timestamptz,
    last_run_at   timestamptz,
    PRIMARY KEY (connection_id, dataset)
);
CREATE INDEX integration_sync_state_due_idx ON integration_sync_state (next_sync_at);

CREATE TABLE integration_records (
    id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    connection_id uuid        NOT NULL REFERENCES integration_connections (id) ON DELETE CASCADE,
    workspace_id  uuid        NOT NULL,
    dataset       text        NOT NULL,
    kind          text        NOT NULL CHECK (kind ~ '^[a-z][a-z0-9_]{1,31}$'),
    external_key  text        NOT NULL CHECK (char_length(external_key) BETWEEN 1 AND 200),
    payload       jsonb       NOT NULL,
    payload_hash  text        NOT NULL,
    occurred_at   timestamptz NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    updated_at    timestamptz NOT NULL DEFAULT now(),
    UNIQUE (connection_id, dataset, external_key)
);
CREATE INDEX integration_records_occurred_idx ON integration_records (connection_id, kind, occurred_at);

CREATE TABLE integration_changes (
    id            bigserial   PRIMARY KEY,
    connection_id uuid        NOT NULL,
    workspace_id  uuid        NOT NULL,
    kind          text        NOT NULL,
    record_id     uuid        NOT NULL,
    op            text        NOT NULL CHECK (op IN ('upsert')),
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX integration_changes_created_idx ON integration_changes (created_at);

-- The highest id ever issued, kept apart so that min/max_available_id never go back when the table is purged.
CREATE TABLE integration_change_counter (
    id      boolean PRIMARY KEY DEFAULT true CHECK (id),
    last_id bigint  NOT NULL DEFAULT 0
);
INSERT INTO integration_change_counter (id, last_id) VALUES (true, 0) ON CONFLICT DO NOTHING;

-- what happened to a connection; never holds a secret
CREATE TABLE integration_audit (
    id            bigserial   PRIMARY KEY,
    connection_id uuid,
    workspace_id  uuid,
    actor_id      uuid,
    action        text        NOT NULL,
    detail        text        NOT NULL DEFAULT '',
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX integration_audit_conn_idx ON integration_audit (connection_id, created_at);
