-- Roles of the service clients that talk to the audit service. The permissions themselves are registered by the audit
-- service at start (permissions.proto); the administrator role has '*' and needs nothing here.
--   audit_recorder    a service that records the events of its API (audit:event:write)
--   audit_anonymizer  identity: asks audit to remove the personal data of a deleted user
INSERT INTO identity_roles (name, description) VALUES
    ('audit_recorder', 'A service client that records audit events'),
    ('audit_anonymizer', 'A service client that removes the personal data of a deleted user from the audit log')
ON CONFLICT DO NOTHING;
INSERT INTO identity_role_permissions (role, permission) VALUES
    ('audit_recorder', 'audit:event:write'),
    ('audit_anonymizer', 'audit:privacy:anonymize')
ON CONFLICT DO NOTHING;
