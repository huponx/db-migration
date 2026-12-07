-- Chess, second step: kid profiles with a server-checked parent PIN and graduation, rush runs, no-show cooldown, chat,
-- tournaments and the opening trainer. Same rules as V1: user ids are plain uuids of identity, no foreign key leaves the
-- database, and EraseMyData removes what is here.

-- ---- kid profiles -------------------------------------------------------------------------------------------------
-- The account itself is the adult; only kid profiles are rows. A kid profile is NOT a user: it is a name under the
-- account of the parent, and graduating one hands its progress to an account of the child's own.
CREATE TABLE chess_profiles (
    id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id     uuid        NOT NULL,
    name         text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 40),
    avatar       text        NOT NULL DEFAULT '',
    created_at   timestamptz NOT NULL DEFAULT now(),
    graduated_at timestamptz,
    graduated_to uuid
);
CREATE INDEX chess_profiles_owner ON chess_profiles (owner_id);

-- Per account: which profile is active (NULL = the adult), the parent PIN (salted argon2id) and its lockout. While a kid
-- profile is active the server only answers the calls a kid may make (see service/kids.go): switching back to the adult
-- needs the PIN, checked here, never in the browser.
CREATE TABLE chess_user_state (
    user_id             uuid        PRIMARY KEY,
    active_profile_id   uuid        REFERENCES chess_profiles (id) ON DELETE SET NULL,
    pin_salt            bytea,
    pin_hash            bytea,
    pin_failures        integer     NOT NULL DEFAULT 0,
    pin_locked_until    timestamptz,
    redeem_failures     integer     NOT NULL DEFAULT 0,
    redeem_locked_until timestamptz,
    updated_at          timestamptz NOT NULL DEFAULT now()
);

-- A one-time code the parent hands to a child who got an account of their own (sha256 of the code, 7 days).
CREATE TABLE chess_graduation_codes (
    code_hash  text        PRIMARY KEY,
    profile_id uuid        NOT NULL REFERENCES chess_profiles (id) ON DELETE CASCADE,
    owner_id   uuid        NOT NULL,
    expires_at timestamptz NOT NULL,
    used_at    timestamptz,
    used_by    uuid,
    created_at timestamptz NOT NULL DEFAULT now()
);

-- ---- rush -------------------------------------------------------------------------------------------------------
-- A run is timed by the server: puzzles of a run count only before deadline_at, three strikes end it.
CREATE TABLE chess_rush_runs (
    id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     uuid        NOT NULL,
    profile_id  text        NOT NULL DEFAULT '',
    started_at  timestamptz NOT NULL DEFAULT now(),
    deadline_at timestamptz NOT NULL,
    ended_at    timestamptz,
    score       integer     NOT NULL DEFAULT 0,
    strikes     integer     NOT NULL DEFAULT 0
);
CREATE INDEX chess_rush_runs_user ON chess_rush_runs (user_id, started_at DESC);
ALTER TABLE chess_puzzle_attempts ADD COLUMN rush_id uuid REFERENCES chess_rush_runs (id) ON DELETE CASCADE;

-- ---- no-show cooldown -----------------------------------------------------------------------------------------------
-- A player who never moved in a game that quick pairing made: the strikes of the last 24 hours decide the cooldown.
CREATE TABLE chess_no_shows (
    user_id    uuid        NOT NULL,
    game_id    uuid        NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, game_id)
);
CREATE INDEX chess_no_shows_recent ON chess_no_shows (user_id, created_at DESC);

-- ---- chat ---------------------------------------------------------------------------------------------------------
CREATE TABLE chess_game_messages (
    game_id    uuid        NOT NULL REFERENCES chess_games (id) ON DELETE CASCADE,
    seq        bigint      NOT NULL,
    user_id    uuid        NOT NULL,
    body       text        NOT NULL CHECK (char_length(body) BETWEEN 1 AND 300),
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (game_id, seq)
);
CREATE INDEX chess_game_messages_user ON chess_game_messages (user_id);

CREATE TABLE chess_chat_mutes (
    user_id       uuid NOT NULL,
    muted_user_id uuid NOT NULL,
    PRIMARY KEY (user_id, muted_user_id)
);

-- ---- tournaments (Swiss) ---------------------------------------------------------------------------------------------
CREATE TABLE chess_tournaments (
    id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    name          text        NOT NULL CHECK (char_length(name) BETWEEN 1 AND 80),
    created_by    uuid        NOT NULL,
    initial_ms    bigint      NOT NULL CHECK (initial_ms >= 0),
    increment_ms  bigint      NOT NULL DEFAULT 0 CHECK (increment_ms >= 0),
    category      text        NOT NULL,
    rated         boolean     NOT NULL DEFAULT true,
    rounds        integer     NOT NULL CHECK (rounds BETWEEN 1 AND 15),
    max_players   integer     NOT NULL DEFAULT 64 CHECK (max_players BETWEEN 2 AND 256),
    status        text        NOT NULL DEFAULT 'registration' CHECK (status IN ('registration', 'running', 'finished', 'cancelled')),
    current_round integer     NOT NULL DEFAULT 0,
    starts_at     timestamptz NOT NULL,
    -- the games of a round are created together; the next round starts when they have all ended
    workspace_id  uuid,
    created_at    timestamptz NOT NULL DEFAULT now(),
    finished_at   timestamptz
);
CREATE INDEX chess_tournaments_open ON chess_tournaments (starts_at) WHERE status IN ('registration', 'running');

CREATE TABLE chess_tournament_players (
    tournament_id uuid          NOT NULL REFERENCES chess_tournaments (id) ON DELETE CASCADE,
    user_id       uuid          NOT NULL,
    score         numeric(5, 1) NOT NULL DEFAULT 0,
    rating        integer       NOT NULL DEFAULT 1500,
    had_bye       boolean       NOT NULL DEFAULT false,
    withdrawn     boolean       NOT NULL DEFAULT false,
    joined_at     timestamptz   NOT NULL DEFAULT now(),
    PRIMARY KEY (tournament_id, user_id)
);
CREATE INDEX chess_tournament_players_user ON chess_tournament_players (user_id);

-- One row per board; a bye has no game and no black player.
CREATE TABLE chess_tournament_pairings (
    tournament_id uuid    NOT NULL REFERENCES chess_tournaments (id) ON DELETE CASCADE,
    round         integer NOT NULL,
    board         integer NOT NULL,
    -- both are NULL-able: erasing a user clears the side they played
    white_id      uuid,
    black_id      uuid,
    game_id       uuid    REFERENCES chess_games (id) ON DELETE SET NULL,
    -- 1-0, 0-1, 1/2-1/2 or 'bye'; NULL while the game runs
    result        text,
    PRIMARY KEY (tournament_id, round, board)
);
CREATE INDEX chess_tournament_pairings_game ON chess_tournament_pairings (game_id) WHERE game_id IS NOT NULL;

-- ---- opening trainer ---------------------------------------------------------------------------------------------------
-- Spaced repetition of the lines of the repertoire (the lines themselves ship with the app); the schedule is SM-2 like
-- the puzzle reviews.
CREATE TABLE chess_opening_progress (
    user_id       uuid             NOT NULL,
    profile_id    text             NOT NULL DEFAULT '',
    line_key      text             NOT NULL,
    ease          double precision NOT NULL DEFAULT 2.5,
    interval_days integer          NOT NULL DEFAULT 0,
    repetitions   integer          NOT NULL DEFAULT 0,
    due_at        timestamptz      NOT NULL DEFAULT now(),
    correct       integer          NOT NULL DEFAULT 0,
    wrong         integer          NOT NULL DEFAULT 0,
    PRIMARY KEY (user_id, profile_id, line_key)
);
CREATE INDEX chess_opening_progress_due ON chess_opening_progress (user_id, profile_id, due_at);

-- ---- where a game came from ---------------------------------------------------------------------------------------
-- challenge: a link or an invitation; queue: quick pairing (the no-show cooldown applies); tournament: a pairing of a round.
ALTER TABLE chess_games ADD COLUMN source text NOT NULL DEFAULT 'challenge' CHECK (source IN ('challenge', 'queue', 'tournament'));
ALTER TABLE chess_games ADD COLUMN tournament_id uuid;
CREATE INDEX chess_games_public ON chess_games (created_at DESC) WHERE visibility = 'public' AND status = 'active';
CREATE INDEX chess_games_workspace ON chess_games (workspace_id, created_at DESC) WHERE workspace_id IS NOT NULL;
