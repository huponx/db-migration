#!/bin/sh
# docker compose only: run Flyway for the database of every service folder under /flyway/migrations.
# FLYWAY_URL_BASE (jdbc:postgresql://postgres:5432), FLYWAY_USER and FLYWAY_PASSWORD come from the environment.
set -eu
for dir in /flyway/migrations/*/; do
  svc=$(basename "$dir")
  echo "== $svc"
  /flyway/flyway -url="$FLYWAY_URL_BASE/$svc" -locations="filesystem:$dir" "${1:-migrate}"
done
