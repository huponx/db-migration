-- Chess: the member role plays, solves puzzles and keeps its learning progress; the permissions themselves are
-- registered by the chess service at its start (protos/chess/v1/permissions.proto).
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('member', 'chess:game:play'),
    ('member', 'chess:game:read'),
    ('member', 'chess:puzzle:play'),
    ('member', 'chess:progress:write')
ON CONFLICT DO NOTHING;
