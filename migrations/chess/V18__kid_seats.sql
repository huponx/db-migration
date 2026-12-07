-- A seat taken by a kid profile (the account of the parent plays, the kid sits). Such a seat never counts in the
-- statistics, the history, the badges or the weakness figures of the account: they are the parent's, not the kid's.
ALTER TABLE chess_game_participants ADD COLUMN kid boolean NOT NULL DEFAULT false;
