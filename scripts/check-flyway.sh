#!/usr/bin/env bash
# Build every service database from its own folder with Flyway, on an empty database, and check what came out:
# the CI job `baseline` and `make check-flyway`. migrations/legacy is not used.
#
#   scripts/check-flyway.sh [service ...]        default: all nine
#
# Per service: CREATE DATABASE flyway_check_<service>, `flyway migrate` on migrations/<service> (V1__baseline.sql and every
# later migration, the way the Jobs of the cluster run it), `flyway validate`, and every table must carry a prefix the
# service owns (lib.sh, svc_patterns): a migration that creates a table of another service fails here. The temporary
# databases are dropped at the end.
#
# Connection: PSQL (lib.sh) for the SQL; Flyway runs in a container (FLYWAY_IMAGE) that must reach the same Postgres:
#   CI (default)  FLYWAY_NETWORK=host  FLYWAY_HOST=localhost     (Postgres service container on localhost:5432)
#   local         make check-flyway sets FLYWAY_NETWORK=t-projects_default FLYWAY_HOST=postgres
# FLYWAY_USER / FLYWAY_PASSWORD default to postgres / postgres.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/lib.sh"
services=("$@"); [ ${#services[@]} -gt 0 ] || services=($SERVICES)

IMAGE=${FLYWAY_IMAGE:-flyway/flyway:13-alpine}
NET=${FLYWAY_NETWORK:-host}
HOST=${FLYWAY_HOST:-localhost}
USER_=${FLYWAY_USER:-postgres}
PASS=${FLYWAY_PASSWORD:-postgres}

cleanup() { for s in "${services[@]}"; do $PSQL -q -X -d postgres -c "DROP DATABASE IF EXISTS flyway_check_$s WITH (FORCE)" >/dev/null 2>&1 || true; done; }
trap cleanup EXIT

flyway() { # flyway SERVICE command...
  local svc=$1; shift
  docker run --rm --network "$NET" -v "$MIGRATIONS_DIR/$svc:/flyway/migrations/$svc:ro" \
    -e FLYWAY_URL="jdbc:postgresql://$HOST:5432/flyway_check_$svc" -e FLYWAY_USER="$USER_" -e FLYWAY_PASSWORD="$PASS" \
    -e FLYWAY_LOCATIONS="filesystem:/flyway/migrations/$svc" -e FLYWAY_CONNECT_RETRIES=5 "$IMAGE" "$@"
}

fail=0
for svc in "${services[@]}"; do
  psqlx postgres -c "DROP DATABASE IF EXISTS flyway_check_$svc WITH (FORCE)" -c "CREATE DATABASE flyway_check_$svc" >/dev/null
  if ! out=$(flyway "$svc" migrate 2>&1 && flyway "$svc" validate 2>&1); then
    echo "FAIL  $svc: flyway"; echo "$out" | tail -15; fail=1; continue
  fi
  covered=""; for p in $(svc_patterns "$svc"); do covered="$covered|^${p//\*/.*}\$"; done
  foreign=$(psqlx "flyway_check_$svc" -At -c "SELECT relname FROM pg_class WHERE relkind IN ('r','p') AND relnamespace = 'public'::regnamespace
      AND NOT relispartition AND relname <> 'flyway_schema_history'" | grep -Ev "${covered#|}" || true)
  if [ -n "$foreign" ]; then echo "FAIL  $svc: tables of another service: $foreign"; fail=1; continue; fi
  n=$(psqlx "flyway_check_$svc" -At -c "SELECT count(*) FROM flyway_schema_history WHERE success")
  echo "ok    $svc ($n migration(s))"
done
[ $fail = 0 ] && echo "every service database builds from its folder" || { echo "flyway check FAILED" >&2; exit 1; }
