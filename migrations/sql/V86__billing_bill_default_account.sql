-- The Finance account a bill is paid from by default: an imported bill gets it from the settings of its connection, and the payment
-- form offers it first. It links nothing by itself (no foreign key: the account can be archived or its access taken away).
ALTER TABLE billing_bills ADD COLUMN default_account_id uuid;
