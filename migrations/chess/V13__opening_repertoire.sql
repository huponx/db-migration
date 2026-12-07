-- My Repertoire of the opening trainer: the lines a learner keeps (the lines themselves ship with the service), a star on
-- the favourites, and a note and a mark on single moves of a line. Like chess_opening_progress it is keyed by (account,
-- profile); the progress of a line (new, learning, mastered, due) is read from chess_opening_progress.
CREATE TABLE chess_opening_repertoire (
    user_id    uuid        NOT NULL,
    profile_id text        NOT NULL DEFAULT '',
    line_key   text        NOT NULL,
    favourite  boolean     NOT NULL DEFAULT false,
    added_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, profile_id, line_key)
);

-- ply is the 0-based index of the move in the line; flag marks the move: star (favourite move), key (the move that matters),
-- trap (easy to get wrong). A row with neither a note nor a flag is deleted, never stored.
CREATE TABLE chess_opening_notes (
    user_id    uuid        NOT NULL,
    profile_id text        NOT NULL DEFAULT '',
    line_key   text        NOT NULL,
    ply        integer     NOT NULL CHECK (ply >= 0 AND ply < 100),
    note       text        NOT NULL DEFAULT '' CHECK (char_length(note) <= 500),
    flag       text        NOT NULL DEFAULT '' CHECK (flag IN ('', 'star', 'key', 'trap')),
    updated_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, profile_id, line_key, ply),
    CHECK (note <> '' OR flag <> '')
);
