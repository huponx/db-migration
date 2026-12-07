-- Chess, takeback: a player who just moved may ask the opponent to undo that move. The clock of the mover before the move is
-- kept with the move so an accepted takeback gives it back exactly (rows made before this migration have none and keep the
-- clock as it is).
ALTER TABLE chess_game_moves ADD COLUMN mover_ms_before bigint;
ALTER TABLE chess_games ADD COLUMN takeback_offer_by text CHECK (takeback_offer_by IN ('w', 'b'));
