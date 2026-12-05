-- A private savings goal is the owner alone: grants belong to restricted goals only.
DELETE FROM finance_savings_goal_access g USING finance_savings_goals s WHERE g.goal_id = s.id AND s.visibility = 'private';
