-- Bills imported by the integration service (an invoice of a provider): where a bill came from and which record it is,
-- unique per connection so that an import is idempotent. billing_integration_cursor is the id of the last integration
-- change this service applied (same idea as billing_finance_cursor).
ALTER TABLE billing_bills
    ADD COLUMN source        text NOT NULL DEFAULT 'manual' CHECK (source IN ('manual', 'template', 'integration')),
    ADD COLUMN connection_id uuid,
    ADD COLUMN external_id   text,
    ADD COLUMN user_edited   boolean NOT NULL DEFAULT false,
    ADD COLUMN provider_paid boolean NOT NULL DEFAULT false;
CREATE UNIQUE INDEX billing_bills_integration_idx ON billing_bills (connection_id, external_id) WHERE connection_id IS NOT NULL;

CREATE TABLE billing_integration_cursor (
    id         boolean     PRIMARY KEY DEFAULT true CHECK (id),
    last_id    bigint      NOT NULL DEFAULT 0,
    updated_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO billing_integration_cursor (id, last_id) VALUES (true, 0) ON CONFLICT DO NOTHING;
