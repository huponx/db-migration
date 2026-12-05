-- Audit service: an append-only record of what users, workspaces and services did.
--
-- audit_events is partitioned by month on occurred_at, so that the purge can drop a whole month cheaply.
-- Fixed here, expensive to change later: severity, visibility, the personal data kept apart (actor_id, ip,
-- user_agent), and the hash chain (shard, seq, prev_hash, hash).
--   severity    1 info, 2 warn, 3 critical
--   visibility  1 internal (administrators), 2 workspace (owner and admins of the workspace), 3 self (the user)
--   result      1 success, 2 failure, 3 denied
--   actor_type  1 user, 2 service, 3 system
--   actor_id    the user id; personal data, set to NULL by the anonymization of a deleted user
--   actor_ref   HMAC-SHA256(pseudonym key, actor id): stable, part of the hash instead of actor_id
--   ip, user_agent  personal data, not part of the hash; removed by the anonymization
--   metadata    canonical JSON text (sorted keys): exactly what the hash covers
--   shard, seq  the chain: 16 shards (by workspace or actor), a gap-free sequence per shard
--   hash        SHA-256 over the canonical event and prev_hash (hex)
CREATE TABLE audit_events (
    id              uuid        NOT NULL,
    occurred_at     timestamptz NOT NULL,
    received_at     timestamptz NOT NULL DEFAULT now(),
    service         text        NOT NULL,
    category        text        NOT NULL,
    action          text        NOT NULL,
    severity        smallint    NOT NULL CHECK (severity BETWEEN 1 AND 3),
    visibility      smallint    NOT NULL CHECK (visibility BETWEEN 1 AND 3),
    result          smallint    NOT NULL CHECK (result BETWEEN 1 AND 3),
    actor_type      smallint    NOT NULL CHECK (actor_type BETWEEN 1 AND 3),
    actor_id        text,
    actor_ref       text        NOT NULL DEFAULT '',
    client_id       text        NOT NULL DEFAULT '',
    workspace_id    uuid,
    target_type     text        NOT NULL DEFAULT '',
    target_id       text        NOT NULL DEFAULT '',
    ip              text,
    user_agent      text,
    request_id      text        NOT NULL DEFAULT '',
    metadata        text        NOT NULL DEFAULT '{}',
    idempotency_key text        NOT NULL DEFAULT '',
    shard           smallint    NOT NULL,
    seq             bigint      NOT NULL,
    prev_hash       text        NOT NULL,
    hash            text        NOT NULL,
    PRIMARY KEY (occurred_at, id)
) PARTITION BY RANGE (occurred_at);

CREATE TABLE audit_events_default PARTITION OF audit_events DEFAULT;

CREATE INDEX audit_events_id_idx           ON audit_events (id);
CREATE INDEX audit_events_workspace_idx    ON audit_events (workspace_id, occurred_at DESC, id DESC) WHERE workspace_id IS NOT NULL;
CREATE INDEX audit_events_actor_idx        ON audit_events (actor_id, occurred_at DESC, id DESC) WHERE actor_id IS NOT NULL;
CREATE INDEX audit_events_category_idx     ON audit_events (category, action, occurred_at DESC);
CREATE INDEX audit_events_severity_idx     ON audit_events (severity, occurred_at DESC);
CREATE INDEX audit_events_actor_vis_idx    ON audit_events (actor_id, visibility, occurred_at DESC, id DESC) WHERE actor_id IS NOT NULL;
CREATE INDEX audit_events_workspace_vis_idx ON audit_events (workspace_id, visibility, occurred_at DESC, id DESC) WHERE workspace_id IS NOT NULL;
CREATE INDEX audit_events_chain_idx        ON audit_events (shard, seq);
CREATE INDEX audit_events_received_idx     ON audit_events (received_at);

-- audit_ensure_partition creates the partition of the month of d (idempotent); the worker calls it for the coming
-- months.
CREATE FUNCTION audit_ensure_partition(d date) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
    from_d date := date_trunc('month', d)::date;
    to_d   date := (date_trunc('month', d) + interval '1 month')::date;
    name   text := 'audit_events_' || to_char(from_d, 'YYYYMM');
BEGIN
    IF to_regclass(name) IS NULL THEN
        EXECUTE format('CREATE TABLE %I PARTITION OF audit_events FOR VALUES FROM (%L) TO (%L)', name, from_d, to_d);
    END IF;
    RETURN name;
END $$;

SELECT audit_ensure_partition((now() - interval '1 month')::date);
SELECT audit_ensure_partition(now()::date);
SELECT audit_ensure_partition((now() + interval '1 month')::date);
SELECT audit_ensure_partition((now() + interval '2 months')::date);

-- The same (service, idempotency_key) is stored once. A unique index of the partitioned table would have to
-- contain occurred_at, so the key lives in a table of its own; the purge forgets keys older than the window.
CREATE TABLE audit_idempotency (
    service         text        NOT NULL,
    idempotency_key text        NOT NULL,
    event_id        uuid        NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (service, idempotency_key)
);
CREATE INDEX audit_idempotency_created_idx ON audit_idempotency (created_at);

-- The head of each chain shard: the last seq and hash. A writer locks the row of its shard, so a shard is gap-free.
CREATE TABLE audit_chain_head (
    shard smallint PRIMARY KEY,
    seq   bigint   NOT NULL,
    hash  text     NOT NULL
);
INSERT INTO audit_chain_head (shard, seq, hash) SELECT s, 0, '' FROM generate_series(0, 15) AS s;

-- The (shard, seq, hash) of an event that was purged. Verification needs the hash of the event before a surviving
-- one; a purge keeps it here, so the chain stays verifiable after any retention rule deleted the rows in the middle.
CREATE TABLE audit_chain_tombstone (
    shard smallint NOT NULL,
    seq   bigint   NOT NULL,
    hash  text     NOT NULL,
    PRIMARY KEY (shard, seq)
);

-- Retention in days; 0 keeps for ever (only when allow_forever). Order of precedence: workspace, category, global.
CREATE TABLE audit_retention (
    id            boolean     PRIMARY KEY DEFAULT true CHECK (id),
    retention_days integer    NOT NULL CHECK (retention_days >= 0),
    allow_forever boolean     NOT NULL DEFAULT false,
    updated_by    text        NOT NULL DEFAULT '',
    updated_at    timestamptz NOT NULL DEFAULT now()
);
INSERT INTO audit_retention (retention_days) VALUES (365);

CREATE TABLE audit_category_retention (
    category       text        PRIMARY KEY,
    retention_days integer     NOT NULL CHECK (retention_days >= 0),
    updated_by     text        NOT NULL DEFAULT '',
    updated_at     timestamptz NOT NULL DEFAULT now()
);
INSERT INTO audit_category_retention (category, retention_days) VALUES ('billing', 730), ('finance', 730), ('dictionary', 90);

CREATE TABLE audit_workspace_retention (
    workspace_id   uuid        PRIMARY KEY,
    retention_days integer     NOT NULL CHECK (retention_days >= 0),
    updated_by     text        NOT NULL DEFAULT '',
    updated_at     timestamptz NOT NULL DEFAULT now()
);

-- Append-only. A delete is allowed to the purge only (it sets audit.purge for its transaction); an update is
-- allowed to the anonymization only, and only to remove actor_id, ip and user_agent. The roles below are the real
-- guard; this trigger stops a mistake of a service that has the table.
CREATE FUNCTION audit_events_guard() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF coalesce(current_setting('audit.purge', true), '') = 'on' THEN
            RETURN OLD;
        END IF;
        RAISE EXCEPTION 'audit_events is append-only' USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF coalesce(current_setting('audit.anonymize', true), '') = 'on'
       AND NEW.actor_id IS NULL AND NEW.ip IS NULL AND NEW.user_agent IS NULL
       AND (NEW.id, NEW.occurred_at, NEW.received_at, NEW.service, NEW.category, NEW.action, NEW.severity, NEW.visibility,
            NEW.result, NEW.actor_type, NEW.actor_ref, NEW.client_id, NEW.workspace_id, NEW.target_type, NEW.target_id,
            NEW.request_id, NEW.metadata, NEW.idempotency_key, NEW.shard, NEW.seq, NEW.prev_hash, NEW.hash)
           IS NOT DISTINCT FROM
           (OLD.id, OLD.occurred_at, OLD.received_at, OLD.service, OLD.category, OLD.action, OLD.severity, OLD.visibility,
            OLD.result, OLD.actor_type, OLD.actor_ref, OLD.client_id, OLD.workspace_id, OLD.target_type, OLD.target_id,
            OLD.request_id, OLD.metadata, OLD.idempotency_key, OLD.shard, OLD.seq, OLD.prev_hash, OLD.hash) THEN
        RETURN NEW;
    END IF;
    RAISE EXCEPTION 'audit_events is append-only' USING ERRCODE = 'insufficient_privilege';
END $$;

CREATE TRIGGER audit_events_guard BEFORE UPDATE OR DELETE ON audit_events
    FOR EACH ROW EXECUTE FUNCTION audit_events_guard();

-- Database roles (NOLOGIN: grant them to the login roles of the services). Created when the migration may; a
-- migration without that privilege skips them and the trigger above stays the guard.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'audit_writer') THEN CREATE ROLE audit_writer NOLOGIN; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'audit_reader') THEN CREATE ROLE audit_reader NOLOGIN; END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'audit_purger') THEN CREATE ROLE audit_purger NOLOGIN; END IF;
    GRANT SELECT, INSERT ON audit_events, audit_idempotency TO audit_writer;
    GRANT UPDATE, DELETE ON audit_idempotency TO audit_writer;
    GRANT SELECT, UPDATE ON audit_chain_head TO audit_writer;
    GRANT SELECT ON audit_events, audit_chain_head, audit_chain_tombstone TO audit_reader;
    GRANT SELECT, DELETE ON audit_events TO audit_purger;
    GRANT SELECT, INSERT, DELETE ON audit_chain_tombstone TO audit_purger;
EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'audit roles skipped: insufficient privilege';
END $$;

-- Exports (CSV, JSONL, PDF), built in the background. A job is taken by one worker at a time (lease_id changes
-- each time, every write checks it); a job whose lease ended is taken again and starts over (the chunks of the
-- lost attempt are deleted first).
--   state       queued | running | done | failed | cancelled | expired
--   filter      the EventFilter as JSON, fixed when the job starts
--   file_name   the name the download gets; the file itself is the rows of audit_export_chunks
CREATE TABLE audit_exports (
    id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    requested_by text        NOT NULL,
    scope        smallint    NOT NULL CHECK (scope BETWEEN 1 AND 3),
    format       smallint    NOT NULL CHECK (format BETWEEN 1 AND 3),
    workspace_id uuid,
    filter       jsonb       NOT NULL DEFAULT '{}',
    locale       text        NOT NULL DEFAULT 'en',
    state        text        NOT NULL DEFAULT 'queued' CHECK (state IN ('queued', 'running', 'done', 'failed', 'cancelled', 'expired')),
    rows_done    bigint      NOT NULL DEFAULT 0,
    rows_total   bigint      NOT NULL DEFAULT 0,
    attempts     integer     NOT NULL DEFAULT 0,
    file_name    text        NOT NULL DEFAULT '',
    size_bytes   bigint      NOT NULL DEFAULT 0,
    sha256       text        NOT NULL DEFAULT '',
    error        text        NOT NULL DEFAULT '',
    lease_id     uuid,
    lease_until  timestamptz,
    heartbeat_at timestamptz,
    cancel       boolean     NOT NULL DEFAULT false,
    created_at   timestamptz NOT NULL DEFAULT now(),
    started_at   timestamptz,
    finished_at  timestamptz,
    expires_at   timestamptz NOT NULL
);
-- one export at a time per user
CREATE UNIQUE INDEX audit_exports_active_idx ON audit_exports (requested_by) WHERE state IN ('queued', 'running');
CREATE INDEX audit_exports_user_idx    ON audit_exports (requested_by, created_at DESC, id DESC);
CREATE INDEX audit_exports_todo_idx    ON audit_exports (created_at) WHERE state IN ('queued', 'running');
CREATE INDEX audit_exports_expires_idx ON audit_exports (expires_at);

-- The file of a finished export, in chunks of at most 1 MiB, so that any replica can serve it (no shared disk).
CREATE TABLE audit_export_chunks (
    export_id uuid    NOT NULL REFERENCES audit_exports (id) ON DELETE CASCADE,
    n         integer NOT NULL,
    data      bytea   NOT NULL,
    PRIMARY KEY (export_id, n)
);

-- Alert rules over the audit log (the worker evaluates them) and the groups that fired lately (cooldown).
CREATE TABLE audit_alert_rules (
    id                 uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    name               text        NOT NULL,
    enabled            boolean     NOT NULL DEFAULT true,
    category           text        NOT NULL DEFAULT '',
    action_prefix      text        NOT NULL DEFAULT '',
    min_severity       smallint    NOT NULL DEFAULT 0,
    result             smallint    NOT NULL DEFAULT 0,
    threshold          integer     NOT NULL CHECK (threshold >= 1),
    window_seconds     integer     NOT NULL CHECK (window_seconds >= 10),
    group_by           text        NOT NULL DEFAULT '' CHECK (group_by IN ('', 'actor', 'ip', 'workspace')),
    cooldown_seconds   integer     NOT NULL DEFAULT 3600 CHECK (cooldown_seconds >= 0),
    recipient_user_ids text[]      NOT NULL DEFAULT '{}',
    updated_by         text        NOT NULL DEFAULT '',
    created_at         timestamptz NOT NULL DEFAULT now(),
    updated_at         timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE audit_alert_fired (
    rule_id  uuid        NOT NULL REFERENCES audit_alert_rules (id) ON DELETE CASCADE,
    group_key text       NOT NULL,
    fired_at timestamptz NOT NULL DEFAULT now(),
    count    integer     NOT NULL,
    PRIMARY KEY (rule_id, group_key)
);

-- The outbox of the services that record events: an event that must not be lost is written here by the service
-- itself (in its own transaction, or the interceptor after it) and sent to the audit service by a relay,
-- at least once (the audit service drops the repeats by idempotency_key).
--   service  the service that wrote the row; each relay takes only its own
--   payload  the EventInput as JSON (protojson)
CREATE TABLE audit_outbox (
    id          bigserial   PRIMARY KEY,
    service     text        NOT NULL,
    payload     jsonb       NOT NULL,
    attempts    integer     NOT NULL DEFAULT 0,
    next_at     timestamptz NOT NULL DEFAULT now(),
    claimed_until timestamptz,
    created_at  timestamptz NOT NULL DEFAULT now(),
    sent_at     timestamptz
);
CREATE INDEX audit_outbox_todo_idx ON audit_outbox (service, next_at) WHERE sent_at IS NULL;
CREATE INDEX audit_outbox_sent_idx ON audit_outbox (sent_at) WHERE sent_at IS NOT NULL;
