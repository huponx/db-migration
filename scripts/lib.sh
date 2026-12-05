# Shared by the scripts of db-migration/scripts (source it, do not run it).
#
# The scripts reach Postgres through two commands, so they run unchanged on a laptop, in CI and on the database host:
#   PSQL      a psql that connects as a superuser WITHOUT a database (the script adds -d). Default: the compose container.
#   PG_DUMP   the matching pg_dump (the script adds the database name last).
#   PSQL_STDIN / PG_DUMP_STDIN are not needed: both commands must read stdin when it is a pipe (docker exec -i).
#     local (default)  docker exec -i t-projects-postgres-1 psql -U postgres
#     CI               psql -h localhost -U postgres           (PGPASSWORD set)
#     database host    sudo -u postgres psql                   (peer auth over the local socket)
PG_CONTAINER=${PG_CONTAINER:-t-projects-postgres-1}
PSQL=${PSQL:-docker exec -i $PG_CONTAINER psql -U postgres}
PG_DUMP=${PG_DUMP:-docker exec -i $PG_CONTAINER pg_dump -U postgres}

# OLD_DB is the shared database the data comes from (local compose: app, clusters: data); MIGRATIONS_DIR holds the
# <service>/ and legacy/ folders (the playbook copies them next to the scripts).
OLD_DB=${OLD_DB:-app}
MIGRATIONS_DIR=${MIGRATIONS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/migrations}

# DB_PREFIX is put before the name of every service database (a rehearsal uses rehearsal_ so it cannot touch real ones).
DB_PREFIX=${DB_PREFIX:-}
svc_db() { echo "${DB_PREFIX}$1"; }

SERVICES="identity workspace finance billing integration calendar dictionary courier audit"

# Table name patterns (psql/pg_dump syntax, * is the only wildcard) a service owns in the shared database.
# async_tasks (gocommon/tasks) and audit_outbox (gocommon/auditclient) are one table in the shared database and one copy
# per service database; the column "service" tells whose row it is.
svc_patterns() {
  case "$1" in
    identity)    echo "identity_* audit_outbox" ;;
    workspace)   echo "workspace_* audit_outbox" ;;
    finance)     echo "finance_* audit_outbox" ;;
    billing)     echo "billing_* audit_outbox" ;;
    integration) echo "integration_*" ;;
    calendar)    echo "calendar_*" ;;
    dictionary)  echo "dictionary_* audit_outbox async_tasks" ;;
    courier)     echo "courier_*" ;;
    audit)       echo "audit_* async_tasks" ;;
    *) echo "unknown service $1" >&2; return 1 ;;
  esac
}
# Value of the "service" column of async_tasks / audit_outbox rows of each service (same as the service name).
svc_uses_outbox() { case "$1" in identity|workspace|finance|billing|dictionary|audit) return 0 ;; *) return 1 ;; esac; }
svc_uses_tasks()  { case "$1" in dictionary|audit) return 0 ;; *) return 1 ;; esac; }
svc_extensions() { case "$1" in dictionary) echo "pg_trgm" ;; finance) echo "btree_gist" ;; esac; }

# -t / -T arguments of pg_dump for the tables of a service. The monthly partitions of audit_events are created by
# audit_ensure_partition at the time the migration runs, so they differ per database and are left out of every comparison.
dump_table_args() {
  local p
  for p in $(svc_patterns "$1"); do printf -- "-t %s " "'$p'"; done
  printf -- "-T 'audit_events_2*'"
}

# psqlx DB [args]  ->  psql on DB, quiet, stopping at the first error
psqlx() { local db=$1; shift; $PSQL -v ON_ERROR_STOP=1 -q -X -d "$db" "$@"; }

# Plain-text pg_dump of DB minus the noise that differs between runs and versions.
clean_dump() { grep -v -e '^\\restrict ' -e '^\\unrestrict ' -e '^-- Dumped ' -e '^-- Started on' -e '^-- Completed on' -e '^-- PostgreSQL database' ; }

# apply_dir DB DIR  ->  run the V*.sql of DIR in version order, each in one transaction like Flyway does
apply_dir() {
  local db=$1 dir=$2 f
  for f in $(ls "$dir"/V*.sql | sort -V); do
    $PSQL -v ON_ERROR_STOP=1 -q -X -1 -d "$db" <"$f" >/dev/null || { echo "failed: $f" >&2; return 1; }
  done
}
