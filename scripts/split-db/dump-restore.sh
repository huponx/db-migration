#!/usr/bin/env bash
# Copy the data of the shared database (OLD_DB) into the nine service databases.
#
#   split-db/dump-restore.sh [service ...]      default: all nine
#
# Needs: the nine databases exist with their baseline applied (Flyway or check-baseline.sh's apply_dir), a superuser
# PSQL/PG_DUMP (the load turns triggers off), and the services stopped (nothing may write to OLD_DB meanwhile).
# Per service: truncate the tables (drops the seed rows of the baseline, the dump carries the real ones), load the
# tables of its prefix with pg_dump --data-only, copy the rows of async_tasks / audit_outbox whose "service" column is
# the service, load audit_events through the parent so every month lands in its partition, then setval every sequence.
# OLD_DB is only read. Safe to run again: it starts with the truncate.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/../lib.sh"
services=("$@"); [ ${#services[@]} -gt 0 ] || services=($SERVICES)

# rows of the two shared tables that belong to no service of this split would be lost silently
for t in async_tasks audit_outbox; do
  lost=$(psqlx "$OLD_DB" -At -c "SELECT string_agg(DISTINCT service, ',') FROM $t WHERE service NOT IN ($(printf "'%s'," $SERVICES | sed 's/,$//'))")
  [ -z "$lost" ] || { echo "ERROR: $t has rows of services without a database: $lost" >&2; exit 1; }
done

for svc in "${services[@]}"; do
  echo "== $svc"
  db=$(svc_db "$svc")
  patterns=$(svc_patterns "$svc")
  # tables of the service in the target (no partitions: truncating the parent empties them)
  tables=$(psqlx "$db" -At -c "SELECT string_agg(quote_ident(relname), ',') FROM pg_class WHERE relkind IN ('r','p')
      AND relnamespace = 'public'::regnamespace AND NOT relispartition AND relname <> 'flyway_schema_history'")
  psqlx "$db" -c "TRUNCATE $tables CASCADE"

  if [ "$svc" = audit ]; then
    # a partition for every month the old database has, so the rows do not pile up in the default partition
    for m in $(psqlx "$OLD_DB" -At -c "SELECT substr(relname, 14, 6) FROM pg_class WHERE relname ~ '^audit_events_[0-9]{6}\$' ORDER BY 1"); do
      psqlx "$db" -At -c "SELECT public.audit_ensure_partition(to_date('${m}01', 'YYYYMMDD'))" >/dev/null
    done
  fi

  # the tables of the prefix; the shared two are copied below, filtered by service
  args=""
  for p in $patterns; do
    case "$p" in audit_outbox|async_tasks) ;; *) args="$args -t '$p'" ;; esac
  done
  # an unpartitioned dump of the partitions would need the same partitions in the target: load through the parent
  eval "$PG_DUMP -d $OLD_DB --data-only --disable-triggers --load-via-partition-root $args -T audit_outbox -T async_tasks" \
    | grep -v -e '^\\restrict ' -e '^\\unrestrict ' | psqlx "$db" >/dev/null

  for t in audit_outbox async_tasks; do
    if [ $t = audit_outbox ]; then svc_uses_outbox "$svc" || continue; else svc_uses_tasks "$svc" || continue; fi
    psqlx "$OLD_DB" -c "COPY (SELECT * FROM $t WHERE service = '$svc') TO STDOUT" | psqlx "$db" -c "COPY $t FROM STDIN"
  done

  # every sequence owned by a column continues after the highest value that column has
  psqlx "$db" >/dev/null <<'SQL'
DO $$
DECLARE r record; m bigint;
BEGIN
  FOR r IN SELECT s.oid::regclass AS seq, d.refobjid::regclass AS tbl, a.attname AS col
           FROM pg_class s JOIN pg_depend d ON d.objid = s.oid AND d.deptype IN ('a', 'i')
           JOIN pg_attribute a ON a.attrelid = d.refobjid AND a.attnum = d.refobjsubid
           WHERE s.relkind = 'S' AND s.relnamespace = 'public'::regnamespace
  LOOP
    EXECUTE format('SELECT max(%I) FROM %s', r.col, r.tbl) INTO m;
    IF m IS NULL THEN PERFORM setval(r.seq, 1, false); ELSE PERFORM setval(r.seq, m, true); END IF;
  END LOOP;
END $$;
SQL
done
echo "done; run split-db/verify.sh"
