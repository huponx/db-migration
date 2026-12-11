-- Chess, the import of the puzzle set from a file. An administrator uploads the Lichess CSV (plain, .gz or .zst); chess keeps it on
-- disk (CHESS_IMPORTS_DIR) and records the import here. chess-worker cuts the file in parts (shards, files on the same disk) and
-- every replica takes a shard at a time: a shard is claimed with FOR UPDATE SKIP LOCKED and a lease, so the shard of a replica that
-- died is taken again. A puzzle is stored by its id, so a shard that runs twice does no harm. The number of shards that wait is the
-- queue size of the workers.

CREATE TABLE chess_puzzle_imports (
    id            uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
    -- pending: waits for a worker; splitting: the file is being cut (its shards may already be imported); running: all shards are
    -- known; done, failed, cancelled: the end
    status        text        NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'splitting', 'running', 'done', 'failed', 'cancelled')),
    filename      text        NOT NULL,
    size          bigint      NOT NULL DEFAULT 0,
    min_popularity integer    NOT NULL DEFAULT 0,
    min_rating    integer     NOT NULL DEFAULT 0,
    max_rating    integer     NOT NULL DEFAULT 4000,
    -- stop after this many puzzles were taken from the file; 0 = no limit
    row_limit     integer     NOT NULL DEFAULT 0,
    shards_total  integer     NOT NULL DEFAULT 0,
    shards_done   integer     NOT NULL DEFAULT 0,
    -- known when the file was cut
    rows_read     bigint      NOT NULL DEFAULT 0,
    rows_skipped  bigint      NOT NULL DEFAULT 0,
    -- summed over the shards that ended
    imported      bigint      NOT NULL DEFAULT 0,
    rejected      bigint      NOT NULL DEFAULT 0,
    -- the first rejected puzzles: [{"id": "...", "reason": "..."}], at most 20
    reasons       jsonb       NOT NULL DEFAULT '[]',
    error         text        NOT NULL DEFAULT '',
    created_by    uuid        NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),
    started_at    timestamptz,
    finished_at   timestamptz,
    -- of the worker that is cutting the file: it renews it; past it another worker starts the cut again
    lease_until   timestamptz
);
CREATE INDEX chess_puzzle_imports_created ON chess_puzzle_imports (created_at DESC);
CREATE INDEX chess_puzzle_imports_open ON chess_puzzle_imports (created_at) WHERE status IN ('pending', 'splitting', 'running');

CREATE TABLE chess_puzzle_import_shards (
    import_id   uuid        NOT NULL REFERENCES chess_puzzle_imports (id) ON DELETE CASCADE,
    seq         integer     NOT NULL,
    -- the puzzles in the shard file (<dir>/<import id>/shards/<seq>.csv)
    puzzles     integer     NOT NULL,
    status      text        NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'running', 'done')),
    attempts    integer     NOT NULL DEFAULT 0,
    lease_until timestamptz,
    PRIMARY KEY (import_id, seq)
);
-- the queue: the shards that still wait or run
CREATE INDEX chess_puzzle_import_shards_open ON chess_puzzle_import_shards (import_id, seq) WHERE status <> 'done';
