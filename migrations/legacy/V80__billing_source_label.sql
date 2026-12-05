-- The name of the provider a bill was imported from ("EVN (electricity)"), for the label "from ..." on the bill. It is filled
-- by the import; the bills imported before are filled here once from the connection they came from.
ALTER TABLE billing_bills ADD COLUMN source_label text NOT NULL DEFAULT '' CHECK (char_length(source_label) <= 100);

UPDATE billing_bills b SET source_label = left(p.name, 100)
FROM integration_connections c JOIN integration_providers p ON p.id = c.provider_id
WHERE b.connection_id = c.id AND b.source = 'integration' AND b.source_label = '';
