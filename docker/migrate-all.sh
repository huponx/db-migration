#!/bin/sh
# docker compose only: run Flyway for the database of every service folder under /flyway/migrations.
# FLYWAY_URL_BASE (jdbc:postgresql://postgres:5432), FLYWAY_USER and FLYWAY_PASSWORD come from the environment.
# One service failing does not stop the others (each has its own database and history); the exit code is non-zero when
# any failed, and the failed services are listed at the end.
set -u
failed=""
for dir in /flyway/migrations/*/; do
  svc=$(basename "$dir")
  echo "== $svc"
  if ! /flyway/flyway -url="$FLYWAY_URL_BASE/$svc" -locations="filesystem:$dir" "${1:-migrate}"; then
    failed="$failed $svc"
  fi
done
if [ -n "$failed" ]; then
  echo "== FAILED:$failed" >&2
  echo "   Every service database is built by Flyway from V1 on an empty database. One that has tables but no" >&2
  echo "   flyway_schema_history was made some other way: drop it (make clean for all of them) and run this again." >&2
  exit 1
fi
