-- Chess, analysis: a name the owner gives a saved analysis to find it again (empty: no name; the opening and the date stand
-- in for it in the lists).
ALTER TABLE chess_analyses ADD COLUMN title text NOT NULL DEFAULT '' CHECK (char_length(title) <= 80);
