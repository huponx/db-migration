-- The bill app is a web app with no service behind it: its only permission, bill:invoice:read, is gone from
-- protos/bill. The catalog row and the grant of the billing role are removed here, because the removal rule of
-- the permission sync only retires a permission that a role still holds.
DELETE FROM identity_role_permissions WHERE permission = 'bill:invoice:read';
DELETE FROM identity_permissions WHERE permission = 'bill:invoice:read';
