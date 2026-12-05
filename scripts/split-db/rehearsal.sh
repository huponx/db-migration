#!/usr/bin/env bash
# Rehearse the cutover on the local Postgres (docker compose), without touching the databases of the running system:
#   1. old database  rehearsal_old        a copy of OLD_DB (default app, the pre-split local database) when it exists,
#                                        else an empty database with the legacy schema V1..V95 (RESET=1 forces that)
#   2. targets       rehearsal_<service>  the nine baselines applied
#   3. dump-restore.sh, then verify.sh (row counts and md5 of every table)
# make split-db-rehearsal            OLD_DB=app (or any database holding the shared schema) to copy its data
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/../lib.sh"
SRC=${OLD_DB:-app}
export OLD_DB=rehearsal_old DB_PREFIX=rehearsal_

drop() { for d in "$@"; do psqlx postgres -c "DROP DATABASE IF EXISTS $d WITH (FORCE)" >/dev/null 2>&1; done; }
drop rehearsal_old; for s in $SERVICES; do drop "rehearsal_$s"; done

if [ "${RESET:-0}" != 1 ] && [ "$($PSQL -At -d postgres -c "SELECT 1 FROM pg_database WHERE datname = '$SRC'")" = 1 ] \
   && [ "$($PSQL -At -d "$SRC" -c "SELECT to_regclass('flyway_schema_history') IS NOT NULL" 2>/dev/null)" = t ]; then
  echo "old database: copy of $SRC"
  psqlx postgres -c "CREATE DATABASE rehearsal_old" >/dev/null
  $PG_DUMP -d "$SRC" --no-owner --no-privileges 2>/dev/null | grep -v -e '^\\restrict ' -e '^\\unrestrict ' | psqlx rehearsal_old >/dev/null
else
  echo "old database: legacy schema, no data (copy a real one with OLD_DB=<database>)"
  psqlx postgres -c "CREATE DATABASE rehearsal_old" >/dev/null
  apply_dir rehearsal_old "$MIGRATIONS_DIR/legacy"
fi
for s in $SERVICES; do
  psqlx postgres -c "CREATE DATABASE $(svc_db "$s")" >/dev/null
  apply_dir "$(svc_db "$s")" "$MIGRATIONS_DIR/$s"
done
"$HERE/dump-restore.sh"
"$HERE/verify.sh"
[ "${KEEP:-0}" = 1 ] || { drop rehearsal_old; for s in $SERVICES; do drop "rehearsal_$s"; done; }
