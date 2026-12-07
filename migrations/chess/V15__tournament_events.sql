-- The notices of the tournament module. A change that somebody must hear of writes its notice in the same transaction
-- (so a notice is never lost and never sent for a change that rolled back); the worker sends the pending ones through
-- courier. `key` is the idempotency key: the same notice is queued once and courier sends it once.
CREATE TABLE chess_tournament_events (
    id            bigserial PRIMARY KEY,
    tournament_id uuid        NOT NULL REFERENCES chess_tournaments (id) ON DELETE CASCADE,
    kind          text        NOT NULL,
    key           text        NOT NULL UNIQUE,
    user_ids      uuid[]      NOT NULL,
    data          jsonb       NOT NULL DEFAULT '{}'::jsonb,
    created_at    timestamptz NOT NULL DEFAULT now(),
    sent_at       timestamptz,
    attempts      int         NOT NULL DEFAULT 0
);

CREATE INDEX chess_tournament_events_pending ON chess_tournament_events (id) WHERE sent_at IS NULL;

-- "Starting soon" is queued once per tournament.
ALTER TABLE chess_tournaments ADD COLUMN starting_soon_at timestamptz;
