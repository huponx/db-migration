-- How many family workspaces a user may be in: one limit for everybody and, optionally, one per user. An admin sets
-- them; without a row the start-up setting of the service (WORKSPACE_MAX_FAMILIES) applies. The count is the number of
-- family workspaces the user is a member of (as before), and a lower limit never removes a workspace.
-- The permissions are registered by the service at its start; an admin holding "*" has them already.

CREATE TABLE workspace_limits (
    id           smallint PRIMARY KEY CHECK (id = 1),
    max_families integer     NOT NULL CHECK (max_families BETWEEN 1 AND 100),
    updated_by   uuid REFERENCES identity_users (id) ON DELETE SET NULL,
    updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE workspace_user_limits (
    user_id      uuid PRIMARY KEY REFERENCES identity_users (id) ON DELETE CASCADE,
    max_families integer     NOT NULL CHECK (max_families BETWEEN 1 AND 100),
    set_by       uuid REFERENCES identity_users (id) ON DELETE SET NULL,
    updated_at   timestamptz NOT NULL DEFAULT now()
);
