-- The outcome of a submitted attempt, so the progress page can show the success rate per theme and the activity per day.
-- Attempts submitted before this migration keep NULL (unknown) and are left out of the theme rates.
ALTER TABLE chess_puzzle_attempts
    ADD COLUMN solved       boolean,
    ADD COLUMN submitted_at timestamptz;

CREATE INDEX chess_puzzle_attempts_user_done ON chess_puzzle_attempts (user_id, submitted_at) WHERE submitted;
CREATE INDEX chess_games_ended ON chess_games (ended_at) WHERE status = 'ended';
