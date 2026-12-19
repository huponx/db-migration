-- A plan whose periods are all paid or waived is "completed": nothing is left to pay, and it is no longer listed among the
-- plans that still run. Only an active plan becomes completed, and it is active again when a payment is undone; settled and
-- cancelled plans keep their status.
ALTER TABLE finance_installment_plans DROP CONSTRAINT finance_installment_plans_status_check;
ALTER TABLE finance_installment_plans ADD CONSTRAINT finance_installment_plans_status_check
    CHECK (status = ANY (ARRAY['active'::text, 'settled'::text, 'cancelled'::text, 'completed'::text]));

-- the plans that are active but already fully paid
UPDATE finance_installment_plans pl SET status = 'completed'
WHERE pl.status = 'active'
  AND NOT EXISTS (SELECT 1 FROM finance_installment_periods p
                  WHERE p.plan_id = pl.id AND p.status IN ('planned', 'charged', 'partially_paid'));
