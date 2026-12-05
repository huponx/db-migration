-- An installment plan may move a due date that falls on a weekly day off or a holiday to the next working day (some
-- banks do). It is a choice of the plan, off by default, and can be changed later: the periods that are not paid are
-- recomputed. The nominal date of a period stays first_due_on + n months, so the shifted dates never drift.
ALTER TABLE finance_installment_plans ADD COLUMN next_business_day boolean NOT NULL DEFAULT false;

-- The country whose calendar decides what a working day is for the workspace. Null: guessed from the time zone and the
-- currency (Asia/Ho_Chi_Minh and VND are VN).
ALTER TABLE finance_settings ADD COLUMN country char(2) CHECK (country ~ '^[A-Z]{2}$');
