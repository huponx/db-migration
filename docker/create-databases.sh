#!/bin/sh
# docker compose only: create the database of every service folder of /migrations when it does not exist yet
# (the Postgres volume may predate the split, so the init directory of the image is not enough).
set -eu
for dir in /migrations/*/; do
  svc=$(basename "$dir")
  [ "$svc" = legacy ] && continue
  psql -h postgres -U postgres -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = '$svc'" | grep -q 1 \
    || psql -h postgres -U postgres -d postgres -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"$svc\""
done
