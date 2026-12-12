-- Picking a random puzzle near a rating seeks by (rating, id) instead of sorting the rating window (the set has millions
-- of puzzles). It also serves the plain rating range, so the single-column index is dropped.
CREATE INDEX chess_puzzles_rating_id ON chess_puzzles (rating, id);
DROP INDEX IF EXISTS chess_puzzles_rating;
