-- Tasks an administrator asks a worker to run now, for every service (gocommon/tasks): one row per (service, kind)
-- holding the latest request of that kind. The API sets it pending, a worker replica of the service claims it
-- (running) and writes the result (done or failed). The result is JSON of the shape the kind defines ('dictionary',
-- 'cleanup': the counts of what it deleted). A running row older than the lease is taken over, so a worker that died
-- does not block the next request. Jobs with many rows per user or with parts (the dictionary exports) keep their
-- own tables.
CREATE TABLE async_tasks (
    service      text        NOT NULL,
    kind         text        NOT NULL,
    status       text        NOT NULL CHECK (status IN ('pending', 'running', 'done', 'failed')),
    requested_at timestamptz NOT NULL,
    started_at   timestamptz,
    finished_at  timestamptz,
    result       jsonb       NOT NULL DEFAULT '{}',
    error        text        NOT NULL DEFAULT '',
    PRIMARY KEY (service, kind)
);
