# Shared by the scripts of db-migration/scripts (source it, do not run it).
#
# PSQL is a psql that connects as a superuser WITHOUT a database (the script adds -d). Default: the compose container.
#   local (default)  docker exec -i t-projects-postgres-1 psql -U postgres
#   CI               psql -h localhost -U postgres           (PGPASSWORD set)
PG_CONTAINER=${PG_CONTAINER:-t-projects-postgres-1}
PSQL=${PSQL:-docker exec -i $PG_CONTAINER psql -U postgres}
MIGRATIONS_DIR=${MIGRATIONS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/migrations}

SERVICES="identity workspace finance billing integration calendar dictionary courier audit chess"

# Table name patterns (psql syntax, * is the only wildcard) a service owns. async_tasks (gocommon/tasks) and audit_outbox
# (gocommon/auditclient) are one copy per service database.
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
    chess)       echo "chess_* audit_outbox" ;;
    *) echo "unknown service $1" >&2; return 1 ;;
  esac
}

# psqlx DB [args]  ->  psql on DB, quiet, stopping at the first error
psqlx() { local db=$1; shift; $PSQL -v ON_ERROR_STOP=1 -q -X -d "$db" "$@"; }
