-- Chess: online games (state, moves, position history, live events), game ratings and matchmaking, puzzles (Glicko-2
-- rating, review schedule, daily puzzle and streak) and learning progress. Own database like audit and billing: the user
-- ids are plain uuids of identity, no foreign key crosses databases, and a user's data is removed by EraseMyData.

-- A game. NO user id lives here: the participants do (chess_game_participants), so that erasing one player anonymises
-- the game for the opponent instead of touching shared rows. The clock is state of the game: the remaining time of each
-- side at `turn_started_at` and the moment the running side flags (`deadline_at`); a move is on time iff now <= deadline_at.
CREATE TABLE chess_games (
    id                  uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    status              text        NOT NULL DEFAULT 'waiting' CHECK (status IN ('waiting', 'active', 'ended')),
    initial_ms          bigint      NOT NULL CHECK (initial_ms >= 0),
    increment_ms        bigint      NOT NULL DEFAULT 0 CHECK (increment_ms >= 0),
    category            text        NOT NULL CHECK (category IN ('bullet', 'blitz', 'rapid', 'classical', 'daily')),
    rated               boolean     NOT NULL DEFAULT false,
    visibility          text        NOT NULL DEFAULT 'private' CHECK (visibility IN ('private', 'workspace', 'friends', 'public')),
    workspace_id        uuid,
    -- the user invited to take the free seat, if any
    invited_user_id     uuid,
    -- a counter of the changes to the game: the sequence number of the live events and the guard of MakeMove
    version             bigint      NOT NULL DEFAULT 0,
    initial_fen         text        NOT NULL,
    fen                 text        NOT NULL,
    white_ms            bigint      NOT NULL,
    black_ms            bigint      NOT NULL,
    -- when the clock of the side to move started running; NULL while no clock runs (waiting, ended)
    turn_started_at     timestamptz,
    deadline_at         timestamptz,
    -- only while waiting for both to be ready: the game is abandoned at this moment
    abort_deadline_at   timestamptz,
    draw_offer_by       text        CHECK (draw_offer_by IN ('w', 'b')),
    result              text        CHECK (result IN ('1-0', '0-1', '1/2-1/2')),
    termination         text,
    created_at          timestamptz NOT NULL DEFAULT now(),
    started_at          timestamptz,
    ended_at            timestamptz,
    CHECK ((status = 'ended') = (ended_at IS NOT NULL))
);
CREATE INDEX chess_games_deadline ON chess_games (deadline_at) WHERE status = 'active';
CREATE INDEX chess_games_abort ON chess_games (abort_deadline_at) WHERE status = 'waiting';
CREATE INDEX chess_games_open ON chess_games (created_at DESC) WHERE status = 'waiting' AND invited_user_id IS NULL;

-- Who plays which colour. user_id is NULL once the player erased their data (erased = true): the seat stays taken, the
-- game is kept for the opponent without a name. A game with no participant left is deleted.
CREATE TABLE chess_game_participants (
    game_id       uuid    NOT NULL REFERENCES chess_games (id) ON DELETE CASCADE,
    color         text    NOT NULL CHECK (color IN ('w', 'b')),
    user_id       uuid,
    erased        boolean NOT NULL DEFAULT false,
    ready         boolean NOT NULL DEFAULT false,
    rating_before integer NOT NULL DEFAULT 1500,
    PRIMARY KEY (game_id, color),
    CHECK (erased OR user_id IS NOT NULL)
);
CREATE INDEX chess_game_participants_user ON chess_game_participants (user_id) WHERE user_id IS NOT NULL;

CREATE TABLE chess_game_moves (
    game_id        uuid        NOT NULL REFERENCES chess_games (id) ON DELETE CASCADE,
    ply            integer     NOT NULL CHECK (ply >= 1),
    uci            text        NOT NULL,
    san            text        NOT NULL,
    -- a retry of the same client_move_id returns the original result instead of failing
    client_move_id text,
    played_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (game_id, ply)
);
CREATE UNIQUE INDEX chess_game_moves_client ON chess_game_moves (game_id, client_move_id) WHERE client_move_id IS NOT NULL;

-- The N + 1 positions of a game, ply 0 (the start) included: the repetition key and the halfmove clock, so a claim is
-- decided from the history and never from one FEN.
CREATE TABLE chess_game_positions (
    game_id  uuid    NOT NULL REFERENCES chess_games (id) ON DELETE CASCADE,
    ply      integer NOT NULL CHECK (ply >= 0),
    key      text    NOT NULL,
    halfmove integer NOT NULL CHECK (halfmove >= 0),
    PRIMARY KEY (game_id, ply)
);
CREATE INDEX chess_game_positions_key ON chess_game_positions (game_id, key);

-- Written in the SAME transaction as the state change: the live stream replays what a client missed from here.
CREATE TABLE chess_game_events (
    game_id    uuid        NOT NULL REFERENCES chess_games (id) ON DELETE CASCADE,
    version    bigint      NOT NULL,
    type       text        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (game_id, version)
);

-- Retries of a non-move action (resign, draw, claim, abort...) and of creating a game or a ticket.
CREATE TABLE chess_requests (
    user_id    uuid        NOT NULL,
    request_id text        NOT NULL,
    kind       text        NOT NULL,
    ref_id     text        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, request_id, kind)
);

CREATE TABLE chess_ratings (
    user_id    uuid             NOT NULL,
    category   text             NOT NULL CHECK (category IN ('bullet', 'blitz', 'rapid', 'classical', 'daily', 'puzzle')),
    rating     double precision NOT NULL DEFAULT 1500,
    deviation  double precision NOT NULL DEFAULT 350,
    volatility double precision NOT NULL DEFAULT 0.06,
    games      integer          NOT NULL DEFAULT 0,
    updated_at timestamptz      NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, category)
);

-- One row per (game, user): a game is rated once however many times the end is processed.
CREATE TABLE chess_rating_changes (
    game_id  uuid             NOT NULL REFERENCES chess_games (id) ON DELETE CASCADE,
    user_id  uuid             NOT NULL,
    category text             NOT NULL,
    before   double precision NOT NULL,
    after    double precision NOT NULL,
    PRIMARY KEY (game_id, user_id)
);

CREATE TABLE chess_matchmaking_tickets (
    id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id       uuid        NOT NULL,
    -- variant|initial|increment|rated: only equal keys are paired
    queue_key     text        NOT NULL,
    initial_ms    bigint      NOT NULL,
    increment_ms  bigint      NOT NULL,
    rated         boolean     NOT NULL,
    category      text        NOT NULL,
    rating        integer     NOT NULL,
    status        text        NOT NULL DEFAULT 'waiting' CHECK (status IN ('waiting', 'matched', 'cancelled', 'expired')),
    game_id       uuid,
    created_at    timestamptz NOT NULL DEFAULT now(),
    last_seen_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX chess_tickets_waiting ON chess_matchmaking_tickets (queue_key, created_at) WHERE status = 'waiting';
-- one live ticket per user
CREATE UNIQUE INDEX chess_tickets_one_per_user ON chess_matchmaking_tickets (user_id) WHERE status = 'waiting';

CREATE TABLE chess_puzzles (
    id        text    PRIMARY KEY,
    fen       text    NOT NULL,
    -- Lichess format: moves[1] is the opponent's move that opens the puzzle, the last one is the user's
    moves     text[]  NOT NULL CHECK (cardinality(moves) >= 2),
    rating    integer NOT NULL DEFAULT 1500,
    themes    text[]  NOT NULL DEFAULT '{}',
    source    text    NOT NULL DEFAULT 'lichess'
);
CREATE INDEX chess_puzzles_rating ON chess_puzzles (rating);
CREATE INDEX chess_puzzles_themes ON chess_puzzles USING gin (themes);

-- An attempt handed out by NextPuzzle; SubmitPuzzle consumes it once.
CREATE TABLE chess_puzzle_attempts (
    id         uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id    uuid        NOT NULL,
    puzzle_id  text        NOT NULL REFERENCES chess_puzzles (id) ON DELETE CASCADE,
    kind       text        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    submitted  boolean     NOT NULL DEFAULT false
);

-- A user's puzzle rating changes at most once per puzzle id: a replay, a daily or a review never rates again.
CREATE TABLE chess_puzzle_rated_results (
    user_id       uuid        NOT NULL,
    puzzle_id     text        NOT NULL REFERENCES chess_puzzles (id) ON DELETE CASCADE,
    solved        boolean     NOT NULL,
    rating_before integer     NOT NULL,
    rating_after  integer     NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, puzzle_id)
);

-- Review scheduling (SM-2) is separate from the rating: it decides WHEN a puzzle comes back.
CREATE TABLE chess_puzzle_reviews (
    user_id       uuid             NOT NULL,
    puzzle_id     text             NOT NULL REFERENCES chess_puzzles (id) ON DELETE CASCADE,
    ease          double precision NOT NULL DEFAULT 2.5,
    interval_days integer          NOT NULL DEFAULT 0,
    repetitions   integer          NOT NULL DEFAULT 0,
    due_at        timestamptz      NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, puzzle_id)
);
CREATE INDEX chess_puzzle_reviews_due ON chess_puzzle_reviews (user_id, due_at);

-- The puzzle of a UTC date, the same for everyone, immutable once the day has begun.
CREATE TABLE chess_daily_puzzles (
    puzzle_date date PRIMARY KEY,
    puzzle_id   text NOT NULL REFERENCES chess_puzzles (id)
);

CREATE TABLE chess_daily_results (
    user_id     uuid        NOT NULL,
    puzzle_date date        NOT NULL,
    solved_at   timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, puzzle_date)
);

-- Derived from chess_daily_results (streakOf: consecutive dates ending today or yesterday); a cache that can be repaired.
CREATE TABLE chess_streaks (
    user_id     uuid    PRIMARY KEY,
    current     integer NOT NULL DEFAULT 0,
    best        integer NOT NULL DEFAULT 0,
    last_date   date
);

CREATE TABLE chess_learn_progress (
    user_id      uuid        NOT NULL,
    -- the learner under the account (a kid profile); '' is the account itself
    profile_id   text        NOT NULL DEFAULT '',
    lesson_key   text        NOT NULL,
    stars        smallint    NOT NULL CHECK (stars BETWEEN 1 AND 3),
    completed_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, profile_id, lesson_key)
);

-- An erasure that was requested; EraseMyData is idempotent and finishes what a crash left.
CREATE TABLE chess_erasures (
    user_id      uuid        PRIMARY KEY,
    requested_at timestamptz NOT NULL DEFAULT now()
);
