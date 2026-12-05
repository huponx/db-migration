-- Switch the maintenance mode of the gateway (banner and block) in the admin app: PUT and DELETE
-- /api/system/maintenance, checked by gatekeeper itself like GET /api/system/status (V13 of the legacy history), so it is
-- a permission of the catalog, declared in protos/system/v1/permissions.proto and registered by identity at start.
-- An admin holding "*" has it already; this row only makes it visible in the catalog before identity has synced.
-- service = 'system' is the owner the sync of that file looks for (a row with service '' would clash with its insert).
INSERT INTO identity_permissions (permission, description, service) VALUES
    ('system:maintenance:write', 'Turn the maintenance mode of the gateway on and off (banner and block) from the admin app', 'system')
ON CONFLICT DO NOTHING;
