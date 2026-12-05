#!/usr/bin/env bash
# Prove that the nine baselines (migrations/<service>/V1__baseline.sql, not the V2.. after it) build the same schema the shared database
# has: the safety net of the split. Any difference is an error.
#
#   scripts/check-baseline.sh          replay the legacy history (V1..V95) into baseline_legacy, the baselines into
#                                      baseline_<service>, and compare schema, functions and seed rows per service
#   scripts/check-baseline.sh --live   compare the REAL shared database (LIVE_DB, default OLD_DB) with the baselines;
#                                      finds a production that drifted from the migration files (hand edits, a half
#                                      applied migration). The seed rows are not compared, the data is live.
#
# Only the temporary databases baseline_* are created and dropped; the compared database is only read.
# Connection: PSQL / PG_DUMP (see lib.sh): local compose container by default, plain psql in CI, the socket on the host.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(dirname "$HERE")"
. "$HERE/lib.sh"

live=0; [ "${1:-}" = "--live" ] && live=1
src=baseline_legacy; [ $live = 1 ] && src=${LIVE_DB:-$OLD_DB}
work=$(mktemp -d); trap 'rm -rf "$work"; for s in $SERVICES legacy; do $PSQL -q -X -d postgres -c "DROP DATABASE IF EXISTS baseline_$s" >/dev/null 2>&1 || true; done' EXIT

recreate() { psqlx postgres -c "DROP DATABASE IF EXISTS $1" -c "CREATE DATABASE $1" >/dev/null; }

if [ $live = 0 ]; then
  recreate baseline_legacy
  apply_dir baseline_legacy "$MIGRATIONS_DIR/legacy"
fi
for s in $SERVICES; do
  recreate "baseline_$s"
  # only V1: the migrations after the baseline (V2, ...) are new changes the legacy history does not have
  $PSQL -v ON_ERROR_STOP=1 -q -X -1 -d "baseline_$s" <"$MIGRATIONS_DIR/$s/V1__baseline.sql" >/dev/null \
    || { echo "FAIL: baseline of $s does not apply" >&2; exit 1; }
done

funcs() { # funcs DB PREFIX: definition of every function of the service, sorted by name
  psqlx "$1" -At -c "SELECT pg_get_functiondef(p.oid) FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
      AND p.prokind = 'f' AND p.proname LIKE '$2\_%' AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
      ORDER BY p.proname"
}
seed_counts() { # seed_counts DB SERVICE: "table rows" of every table of the service, one per line
  local q p
  q=$(psqlx "$1" -At -c "SELECT string_agg(format('SELECT %L AS t, count(*) AS n FROM %I', relname, relname), ' UNION ALL ' ORDER BY relname)
      FROM pg_class WHERE relkind IN ('r','p') AND relnamespace = 'public'::regnamespace AND NOT relispartition
      AND ($(for p in $(svc_patterns "$2"); do printf "relname LIKE '%s' OR " "${p//\*/%}"; done) false) AND relname NOT LIKE 'audit\_events\_2%'")
  psqlx "$1" -At -c "SELECT 'seed ' || t || ' ' || n FROM ($q) x ORDER BY t"
}
exts() { psqlx "$1" -At -c "SELECT extname FROM pg_extension WHERE extname <> 'plpgsql' ORDER BY 1"; }

fail=0
for s in $SERVICES; do
  db=baseline_$s; args=$(dump_table_args "$s")
  eval "$PG_DUMP -d $src --schema-only --no-owner --no-privileges --no-comments $args" | clean_dump >"$work/$s.src.sql"
  eval "$PG_DUMP -d $db  --schema-only --no-owner --no-privileges --no-comments $args" | clean_dump >"$work/$s.new.sql"
  funcs $src "$s" >>"$work/$s.src.sql"; funcs $db "$s" >>"$work/$s.new.sql"
  # a baseline only needs the extensions its tables use; the shared database has all of them
  for e in $(svc_extensions "$s"); do exts $db | grep -qx "$e" || echo "missing extension $e" >>"$work/$s.new.sql"; done
  if [ $live = 0 ]; then
    # seed rows: same number per table (ids made by gen_random_uuid() and timestamps differ per replay)
    for side in src new; do
      d=$db; [ $side = src ] && d=$src
      seed_counts "$d" "$s" >>"$work/$s.$side.sql"
    done
  fi
  if diff -u "$work/$s.src.sql" "$work/$s.new.sql" >"$work/$s.diff"; then
    echo "ok    $s"
  else
    echo "FAIL  $s: baseline differs from $src"; head -60 "$work/$s.diff"; fail=1
  fi
done

# every table of the shared database belongs to exactly one service
covered=""; for s in $SERVICES; do for p in $(svc_patterns "$s"); do covered="$covered|^${p//\*/.*}\$"; done; done
orphans=$(psqlx "$src" -At -c "SELECT relname FROM pg_class WHERE relkind IN ('r','p') AND relnamespace = 'public'::regnamespace
    AND NOT relispartition AND relname <> 'flyway_schema_history'" | grep -Ev "${covered#|}" || true)
if [ -n "$orphans" ]; then echo "FAIL  tables of no service: $orphans"; fail=1; fi

[ $fail = 0 ] && echo "baselines equal $src" || { echo "baselines DIFFER from $src" >&2; exit 1; }
