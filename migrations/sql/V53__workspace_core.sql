-- Workspaces: the place several apps (finance, later bill) keep their data in. A workspace is personal (one per
-- user, created on the first ListWorkspaces) or a family (any number of members). Nothing here knows the apps:
-- their tables refer to workspace_workspaces(id) ON DELETE CASCADE, so deleting a workspace deletes their rows.
-- The permissions themselves are registered by the service at its start (identity_permissions is written by the
-- services since V38); the role only has to hold the names.
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('member', 'workspace:workspace:read'),
    ('member', 'workspace:workspace:write')
ON CONFLICT DO NOTHING;

CREATE TABLE workspace_workspaces (
    id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    kind              text        NOT NULL CHECK (kind IN ('personal', 'family')),
    name              text        NOT NULL DEFAULT '' CHECK (char_length(name) <= 100),
    created_by        uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    -- Set only for the personal workspace: the unique index makes "one personal workspace per user" a fact of the
    -- database, so two tabs or two replicas creating it at once cannot make two.
    personal_owner_id uuid REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at        timestamptz NOT NULL DEFAULT now(),
    CHECK ((kind = 'personal') = (personal_owner_id IS NOT NULL))
);
CREATE UNIQUE INDEX workspace_workspaces_personal_owner_idx ON workspace_workspaces (personal_owner_id)
    WHERE kind = 'personal';

CREATE TABLE workspace_members (
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    user_id      uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    role         text        NOT NULL CHECK (role IN ('owner', 'admin', 'member')),
    joined_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (workspace_id, user_id)
);
CREATE INDEX workspace_members_user_idx ON workspace_members (user_id);
-- At most one owner per workspace.
CREATE UNIQUE INDEX workspace_members_owner_idx ON workspace_members (workspace_id) WHERE role = 'owner';

CREATE TABLE workspace_invites (
    id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    workspace_id uuid        NOT NULL REFERENCES workspace_workspaces (id) ON DELETE CASCADE,
    -- SHA-256 of the token of the link; the token itself is shown once and never stored.
    token_hash   bytea       NOT NULL UNIQUE,
    -- Lower case. NULL = a link anyone signed in can accept; set = only a verified account with this email.
    email        text,
    role         text        NOT NULL CHECK (role IN ('admin', 'member')),
    created_by   uuid        NOT NULL REFERENCES identity_users (id) ON DELETE CASCADE,
    created_at   timestamptz NOT NULL DEFAULT now(),
    expires_at   timestamptz NOT NULL,
    used_at      timestamptz,
    used_by      uuid REFERENCES identity_users (id) ON DELETE SET NULL,
    revoked_at   timestamptz
);
CREATE INDEX workspace_invites_workspace_idx ON workspace_invites (workspace_id, created_at DESC);
