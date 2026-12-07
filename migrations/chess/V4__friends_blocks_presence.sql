-- Chess, community: friends (a request the other accepts), blocks and a heartbeat that says who is online. User ids are
-- plain uuids of identity (no foreign key leaves the database); EraseMyData removes every row of the user.

-- One row per pair, user_a < user_b, so a pair can never be stored twice. `requested_by` is the side that asked.
CREATE TABLE chess_friendships (
    user_a       uuid        NOT NULL,
    user_b       uuid        NOT NULL,
    requested_by uuid        NOT NULL,
    status       text        NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'accepted')),
    created_at   timestamptz NOT NULL DEFAULT now(),
    accepted_at  timestamptz,
    PRIMARY KEY (user_a, user_b),
    CHECK (user_a < user_b),
    CHECK (requested_by IN (user_a, user_b))
);
CREATE INDEX chess_friendships_b ON chess_friendships (user_b);

-- Whoever blocks cannot be challenged by, nor befriended by, the blocked user (and the other way round it is refused too).
CREATE TABLE chess_blocks (
    user_id         uuid        NOT NULL,
    blocked_user_id uuid        NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, blocked_user_id),
    CHECK (user_id <> blocked_user_id)
);
CREATE INDEX chess_blocks_blocked ON chess_blocks (blocked_user_id);

-- A user is online when last_seen_at is under two minutes old; the web app beats every minute while the app is open.
CREATE TABLE chess_presence (
    user_id      uuid        PRIMARY KEY,
    last_seen_at timestamptz NOT NULL DEFAULT now()
);

-- Incoming challenges are looked up by the invited user.
CREATE INDEX chess_games_invited ON chess_games (invited_user_id) WHERE invited_user_id IS NOT NULL AND status = 'waiting';

-- A rematch is a challenge with a source of its own (so it is not counted or listed as a first challenge).
ALTER TABLE chess_games DROP CONSTRAINT chess_games_source_check;
ALTER TABLE chess_games ADD CONSTRAINT chess_games_source_check CHECK (source IN ('challenge', 'rematch', 'queue', 'tournament'));
