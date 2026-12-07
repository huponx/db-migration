-- Chess, second step: kid profiles, chat, tournaments and the opening trainer. The member role gets them; the permissions
-- themselves are registered by the chess service at its start (protos/chess/v1/permissions.proto).
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('member', 'chess:profile:manage'),
    ('member', 'chess:social:play'),
    ('member', 'chess:tournament:play'),
    ('member', 'chess:tournament:create'),
    ('member', 'chess:opening:play')
ON CONFLICT DO NOTHING;
