FROM flyway/flyway:13-alpine

# One folder per service (migrations/<service>/V1__baseline.sql, V2__...) and migrations/legacy (V1..V95 of the old shared
# database). Each Flyway Job sets FLYWAY_LOCATIONS=filesystem:/flyway/migrations/<service> and the URL of that service's
# database (flyway_schema_history lives in each database). Only the Job of the old shared database uses
# filesystem:/flyway/migrations/legacy (to bring `data` from V92 to V95 before the split; remove it after the cutover).
# Never point a Job at /flyway/migrations itself: Flyway reads it recursively and would mix every folder.
COPY migrations/ /flyway/migrations/

# Local only (docker compose): migrate every service database in turn. Clusters run one Job per service instead.
COPY docker/migrate-all.sh /flyway/migrate-all.sh

# The entrypoint is the Flyway CLI. The Job template passes the
# "migrate" command along with connection flags via env vars, so no
# CMD override is needed here.
