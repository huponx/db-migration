-- Chess, analysis: the review of a game kept on the server (the browser's Stockfish scores it, the server validates the
-- shape and recomputes accuracy and classes), the opening it is named after, an optional share link and the personal
-- puzzles taken from the player's own mistakes. Same rules as before: user ids are plain uuids of identity, no foreign key
-- leaves the database, EraseMyData removes every row of the user.

CREATE TABLE chess_analyses (
    id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid        NOT NULL,
    -- the online game it reviews, when it is one (no foreign key: the game may be erased by the opponent)
    game_id     uuid,
    -- sha256 of the moves: a game is stored once per user, a new analysis of it replaces the old one
    moves_key   text        NOT NULL,
    moves       text[]      NOT NULL,
    -- [{"k":"cp","v":12,"b":"e2e4"}, ...] one per position, White's point of view, b = the engine's best move
    scores      jsonb       NOT NULL,
    side        text        NOT NULL DEFAULT '' CHECK (side IN ('', 'w', 'b')),
    result      text        NOT NULL DEFAULT '',
    eco         text        NOT NULL DEFAULT '',
    opening     text        NOT NULL DEFAULT '',
    acc_white   real        NOT NULL,
    acc_black   real        NOT NULL,
    algo        integer     NOT NULL,
    share_token text        UNIQUE,
    created_at  timestamptz NOT NULL DEFAULT now(),
    UNIQUE (user_id, moves_key)
);
CREATE INDEX chess_analyses_user ON chess_analyses (user_id, created_at DESC);
CREATE INDEX chess_analyses_game ON chess_analyses (user_id, game_id) WHERE game_id IS NOT NULL;

-- A position where the player went wrong: find the move the engine wanted. `solved` is NULL until the first attempt.
CREATE TABLE chess_personal_puzzles (
    id              uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         uuid        NOT NULL,
    analysis_id     uuid        NOT NULL REFERENCES chess_analyses (id) ON DELETE CASCADE,
    ply             integer     NOT NULL,
    fen             text        NOT NULL,
    side            text        NOT NULL CHECK (side IN ('w', 'b')),
    played          text        NOT NULL,
    best            text        NOT NULL,
    cls             text        NOT NULL,
    win_loss        real        NOT NULL,
    attempts        integer     NOT NULL DEFAULT 0,
    solved          boolean,
    last_attempt_at timestamptz,
    created_at      timestamptz NOT NULL DEFAULT now(),
    UNIQUE (analysis_id, ply)
);
CREATE INDEX chess_personal_puzzles_user ON chess_personal_puzzles (user_id, solved, created_at DESC);
