#!/usr/bin/env bash
# Compare OLD_DB with the nine service databases after dump-restore.sh: for every table the number of rows and an md5
# of all rows (VERIFY_FAST=1: counts only). async_tasks / audit_outbox are compared on the rows of the service.
#
#   split-db/verify.sh [service ...]
# Exit code 1 on any difference. It only reads.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
. "$HERE/../lib.sh"
services=("$@"); [ ${#services[@]} -gt 0 ] || services=($SERVICES)

# stat DB TABLE [SERVICE] -> "count md5"
stat() {
  local where=""; [ -n "${3:-}" ] && where="WHERE t.service = '$3'"
  local sum="'-'"; [ "${VERIFY_FAST:-0}" = 1 ] || sum="coalesce(md5(string_agg(t::text, E'\\n' ORDER BY t::text)), '')"
  psqlx "$1" -At -F' ' -c "SELECT count(*), $sum FROM public.\"$2\" t $where"
}

fail=0; total=0
for svc in "${services[@]}"; do
  db=$(svc_db "$svc")
  tables=$(psqlx "$db" -At -c "SELECT relname FROM pg_class WHERE relkind IN ('r','p') AND relnamespace = 'public'::regnamespace
      AND NOT relispartition AND relname <> 'flyway_schema_history' ORDER BY 1")
  for t in $tables; do
    filter=""; case "$t" in audit_outbox|async_tasks) filter=$svc ;; esac
    a=$(stat "$OLD_DB" "$t" $filter); b=$(stat "$db" "$t" $filter); total=$((total+1))
    if [ "$a" != "$b" ]; then echo "DIFF  $svc.$t  old=[$a] new=[$b]"; fail=1; fi
  done
  echo "checked $svc ($(echo $tables | wc -w) tables)"
done
[ $fail = 0 ] && echo "verify OK: $total tables identical" || { echo "verify FAILED" >&2; exit 1; }
