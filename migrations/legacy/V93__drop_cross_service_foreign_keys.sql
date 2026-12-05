-- Prepare the split of the database by service: no foreign key may cross a service boundary (the prefix of the table
-- name is the owner: identity_, workspace_, finance_, billing_, integration_, calendar_, dictionary_, audit_). The
-- columns stay (uuid, no constraint); what a delete of a user or a workspace used to cascade over is now cleaned by
-- the owner of the data (see README "Deleting a user" and "Deleting a workspace").
--
-- The constraints are found in the catalog instead of by name: V15..V78 named none of them.
DO $$
DECLARE
    fk record;
BEGIN
    FOR fk IN
        SELECT c.conrelid::regclass AS tbl, c.conname
        FROM pg_constraint c
        JOIN pg_class t ON t.oid = c.conrelid
        JOIN pg_class r ON r.oid = c.confrelid
        JOIN pg_namespace n ON n.oid = t.relnamespace
        WHERE c.contype = 'f'
          AND n.nspname = current_schema()
          AND split_part(t.relname, '_', 1) <> split_part(r.relname, '_', 1)
        ORDER BY t.relname, c.conname
    LOOP
        EXECUTE format('ALTER TABLE %s DROP CONSTRAINT %I', fk.tbl, fk.conname);
    END LOOP;
END $$;

-- Per-service mark that the data of a deleted user is gone. identity deletes the row of the user when every service in
-- IDENTITY_PURGE_SERVICES marked it and IDENTITY_PURGE_GRACE has passed. It replaces identity_users.purged_at, which
-- only the dictionary used; the column stays for the rows already marked.
CREATE TABLE identity_user_purge_marks (
    user_id   uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    service   text        NOT NULL,
    purged_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, service)
);
INSERT INTO identity_user_purge_marks (user_id, service, purged_at)
SELECT id, 'dictionary', purged_at FROM identity_users WHERE deleted_at IS NOT NULL AND purged_at IS NOT NULL;

-- Service roles of the new internal RPCs (the permissions are registered by identity and workspace at start).
--   workspace_directory_reader  finance, billing: name, kind and members of any workspace
--   identity_user_purger        every service that keeps data per user: work the list of deleted accounts
INSERT INTO identity_roles (name, description) VALUES
    ('workspace_directory_reader', 'A service client that reads the name, kind and members of any workspace'),
    ('identity_user_purger', 'A service client that purges its data of deleted accounts and marks it done')
ON CONFLICT DO NOTHING;
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('workspace_directory_reader', 'workspace:directory:read'),
    ('identity_user_purger', 'identity:user:purge')
ON CONFLICT DO NOTHING;
