-- A private account is the owner alone: grants belong to restricted accounts only.
DELETE FROM finance_account_access g USING finance_accounts a WHERE g.account_id = a.id AND a.visibility = 'private';
