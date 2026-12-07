-- Which kid profile sat at a seat (V18 only said that a kid did): the history, the progress and the statistics of a kid
-- profile are made of the seats that carry its id. A tournament registration made by a kid profile carries it too, so the
-- games of the tournament are seated with it.
ALTER TABLE chess_game_participants ADD COLUMN kid_profile uuid;
ALTER TABLE chess_tournament_players ADD COLUMN kid_profile uuid;
CREATE INDEX chess_game_participants_kid ON chess_game_participants (kid_profile) WHERE kid_profile IS NOT NULL;

-- The puzzles a kid profile tried are the profile's, not the account's ('' = the account itself, like chess_learn_progress).
ALTER TABLE chess_puzzle_attempts ADD COLUMN profile_id text NOT NULL DEFAULT '';
