# db-migration

[Flyway](https://flywaydb.org/) database migrations for PostgreSQL, built as a container image and deployed as a Kubernetes Job by ArgoCD (Helm chart `charts/db-migration`, a thin wrapper around the shared `migration-job` chart).

## Repository layout

```
.
├── Dockerfile                      # flyway/flyway image + the SQL scripts of the nine services
├── migrations/
│   ├── <service>/                  # V1__baseline.sql, V2__<description>.sql, ... one folder (and flyway_schema_history) per service:
│   │                               #   identity workspace finance billing integration calendar dictionary courier audit
│   └── legacy/                     # V1..V95 of the old shared database: history, tests, check-baseline; in the image only for the Job of `data`
├── scripts/
│   ├── lib.sh                      # PSQL / PG_DUMP, the tables each service owns
│   ├── gen-baseline.sh             # writes migrations/<service>/V1__baseline.sql from migrations/legacy
│   ├── check-baseline.sh           # baselines == legacy history (or, with --live, == the real shared database)
│   ├── check-migrations.py         # folder names, versions, one service per migration
│   └── split-db/                   # cutover tools: dump-restore.sh, verify.sh, rehearsal.sh
├── docker/                         # local only: create-databases.sh, migrate-all.sh
├── charts/
│   └── db-migration/               # wrapper chart (dependency: migration-job from oci://ghcr.io/huponx/charts)
│       ├── Chart.yaml
│       └── values.yaml             # ArgoCD hook + sync wave defaults
├── docker-compose.yml              # local PostgreSQL + the nine databases + Flyway for each
└── .github/
    ├── config/ci.yaml              # CI contract read by huponx/actions
    └── workflows/{pr,main,staging,production}.yml
```

## How it works

1. **Build** a Docker image with Flyway and the versioned SQL scripts (`ghcr.io/huponx/db-migration:<version>`).
2. **Package** the chart `charts/db-migration` with the same version (`oci://ghcr.io/huponx/charts/db-migration`).
3. A deployment PR in `mm-deploy` bumps `targetRevision` of `applications/<env>/db-migration-<service>.yaml` (nine Applications, one per database, each with `FLYWAY_LOCATIONS=filesystem:/flyway/migrations/<service>`; the deployment PR of the CI bumps all nine files at once (`file: "applications/{env}/{app}-*.yaml"` in `.github/config/ci.yaml`)). ArgoCD syncs it and runs the Job as a `Sync` hook (sync wave `-5`, the config map at `-6`), so migrations finish before the application waves.
4. Database credentials come from existing Kubernetes Secrets (`secrets:` in the Application values); they are never stored in git.

## Local run

```bash
docker compose up --build        # PostgreSQL, the nine databases (dbinit), then Flyway `migrate` for each
docker compose down -v           # reset
make check-baseline              # prove the baselines build the schema of the legacy V1..V95 (temporary databases)
make psql DB_NAME=finance        # psql in one service database
```

## Adding a new migration

1. Create a file in the folder of **the service the change belongs to** (`migrations/<service>/`) following the Flyway naming convention. The next version is the highest in that folder plus one (`V2__add_audit_log.sql`); the baseline is `V1`:

   ```
   V<version>__<description>.sql      # versioned, applied once, in version order
   R__<description>.sql               # repeatable, re-applied when its checksum changes
   ```

   A migration touches only the tables of its service (`scripts/check-migrations.py`, run by the CI job `baseline` and by `make check-tables`). Never edit `V1__baseline.sql` or `migrations/legacy`.

2. Open a PR. The `pr` flow checks the file names of every folder under `migrations/` (`flyway-lint`, `migrations-per-folder: true`), the job `baseline` runs `scripts/check-migrations.py` and `scripts/check-baseline.sh` (Postgres service container), the flow builds the image, scans it with Trivy and lints the chart. The SQL itself is not analysed: run it against the local PostgreSQL first.
3. After the merge to `main`, the `dev` deployment PR in `mm-deploy` is created and auto-merged; staging and production follow the release flow below.

## Table ownership

Tables use lower snake case and a domain prefix, and **the prefix is the owner**: `identity_*`, `workspace_*`, `finance_*`, `billing_*`, `integration_*`, `calendar_*`, `dictionary_*`, `audit_*` (courier, gatekeeper and bvchain have no tables). New tables must be plural.

Every service has a database of its own (`identity`, `workspace`, `finance`, `billing`, `integration`, `calendar`, `dictionary`, `courier`, `audit`; the cluster databases are named the same, `data` is the old shared one), so:

- **A service reads and writes only its own tables.** Another service's data comes through RPC (`gocommon/workspaceclient` Directory for members, names and kinds of workspaces, `gocommon/identityclient` for users, the `*client.Resetter` for the data of a workspace) and, where SQL needs it, goes in as a parameter (`$1::uuid[]` with the member ids). `make check-grants` (`scripts/check-service-grants.sh`) goes further: it gives every service a database role that can touch only its own tables and runs the service's tests as that role, so any cross-service query fails with `permission denied`. `make check-tables` (`scripts/check-service-tables.py`) fails on a table of another service in the SQL of the Go code and tests, and on a migration from V93 on that touches tables outside the service of its file name (`V95__finance_x.sql` may touch only `finance_*`).
- **No foreign key crosses a service.** V93 dropped them all (the columns stay, plain `uuid`); foreign keys inside a service stay. There is no cascade from a user or a workspace into another service: the owner of the data deletes it (see below).
- **No trigger or function reads another service's table.** V94 removed the lookups of `workspace_workspaces` from the finance guards.
- **A migration file belongs to one service**: it lives in `migrations/<service>/` and does not mix data of several services (V18 and V92 of the legacy history did; they are history and are not edited).
- **`async_tasks` and `audit_outbox` belong to `gocommon`**, not to a service: the DDL is in `gocommon/tasks/schema.sql` and `gocommon/auditclient/schema.sql` (embedded as `Schema`; a gocommon test compares both with V52 and V88). Every row has the column `service` and a service reads only its own rows, so sharing one table is harmless now and each service copies the file into its own database later. Users: `async_tasks` by dictionary and audit; `audit_outbox` by identity, workspace, finance, billing and dictionary (audit only if it uses `UseOutbox` itself).
- Extensions per service for later: `pg_trgm` (dictionary), `btree_gist` (finance).

### Seed data of RBAC

About 17 migrations insert into `identity_permissions`, `identity_roles` and `identity_role_permissions` for other services (V18 also mixes dictionary tables, V92 finance guards and roles). They are history, applied once, and are not edited. For a **new** identity database the source of truth is not these files but identity itself: permissions come from each service at start (`RegisterPermissions` through `gocommon/permsync`, declared in `protos/*/v1/permissions.proto`), and roles, role grants, clients and exchange policies come from `SETUP_CONFIG` of `identity-setup` (`scripts/local.sh`, `mm-deploy`). A new role goes in `SETUP_CONFIG`, or in an identity migration (`V<n>__identity_*.sql`, as V93 did for `workspace_directory_reader` and `identity_user_purger`), never in the migration of another service.

`V80__billing_source_label.sql` (a backfill that joins billing with integration) was a one-time script for the shared database and is not part of a new billing database.

## Deleting a user

**Never run `DELETE FROM identity_users` directly** (in code, a migration or by hand): the delete of a user with 1,000,000 words in one statement is a long lock, a huge WAL and a transaction that can time out. There are no foreign keys into `identity_users` from other services any more (V93); the cleanup is a protocol:

1. `DELETE /api/users/{id}` (identity `DeleteUser`, soft): sets `identity_users.deleted_at`, disables the user, anonymizes the email and name (the email can be registered again), empties the small tables of identity and revokes the sessions. `GetUser` skips deleted users; `GetUsers` returns them with `deleted = true`.
2. Every service that keeps data per user runs a purge loop (`gocommon/identityclient` `Purger`): `ListDeleted(service, after, limit)` (RPC `ListDeletedUsers`), delete its own rows of each user in batches, each in a short transaction (dictionary: under the advisory lock of the user, the one of `SaveWord`), then `MarkPurged` (a row of `identity_user_purge_marks`). A service that finds rows written after its purge calls `MarkPurged(false)` so the purge runs again.
3. identity deletes the `identity_users` row (`FinishUserDelete`) when every service in `IDENTITY_PURGE_SERVICES` marked the user and `IDENTITY_PURGE_GRACE` (default 30 days) has passed since the delete. **A service that starts to keep data per user must run a purge loop and be added to `IDENTITY_PURGE_SERVICES`**, otherwise its rows stay behind (they are only ids, but they are personal data). The client of the service needs the role `identity_user_purger`.

What each service does with the rows of a deleted user is decided per column and written in a comment next to its purge loop: personal data is deleted, `created_by`-style history of a shared workspace stays (an id without a person behind it), nullable references are set to NULL.

## Deleting a workspace

A workspace is a row of `workspace_workspaces`, and finance, billing and integration keep rows with its id. There is no cascade (and no foreign key to stop a late write, such as a page that was still open when the workspace was deleted): `DeleteWorkspace` (family) and `ResetWorkspace` (personal) call `ResetWorkspaceData` of finance, billing and integration, in that order (`remove = true` for a delete: nothing is recreated, settings included), and delete the workspace row last. A call that fails in the middle is safe to repeat. As a safety net, finance, billing and integration each run an **orphan sweep** (`gocommon/workspaceclient` `Sweeper`, every `*_ORPHAN_SWEEP_EVERY`, default 6h, `0` turns it off): it lists the workspace ids the service holds rows for, asks the workspace service which of them exist, and removes the data of the ones that do not. It removes nothing on a guess: a workspace counts as gone only when the batch answer leaves it out and an uncached lookup says NOT_FOUND, any other error stops the run, a page of ten or more ids that the workspace service knows none of is refused, and one run removes at most 20 workspaces. The client of each service needs the role `workspace_directory_reader`. The finance guards on the ledger, savings entries and budget rules (V94) allow a DELETE only under `SET LOCAL finance.reset_workspace = '<workspace id>'`, which the finance service sets in the transaction that removes the data of the workspace.

## Splitting the database (runbook)

The shared database (`app` locally, `data` in the cluster) was split into one database per service, on the same Postgres server (`postgres-external`), each with the roles `<service>-user-migration` (owner, DDL, Flyway), `<service>-user-rw` (DML, the service) and `<service>-user-ro`. `data` and its three users stay until the cutover is stable.

**Baselines.** The legacy history mixes services (V18, V92, ...) and cannot be replayed filtered by prefix, so every service starts at `migrations/<service>/V1__baseline.sql`: its extensions, its functions, `pg_dump --schema-only` of its tables (with the `gocommon` tables `async_tasks` / `audit_outbox` where it uses them) and the seed rows the legacy migrations inserted (the RBAC rows of every service are in the `identity` baseline: they are `identity_*` rows). `scripts/gen-baseline.sh` writes them from `migrations/legacy`; `scripts/check-baseline.sh` is the safety net:

| Where | What |
|---|---|
| `make check-baseline` | local: replays `legacy` into `baseline_legacy` and the baselines into `baseline_<service>`, compares schema, functions and seed row counts per service |
| CI job `baseline` (`.github/workflows/pr.yml`, Postgres 16 service container) | the same on every PR; **add `baseline` to the required checks of the rulesets of `main` and `release*`**, or it does not block a merge |
| `check-baseline.sh --live` (playbook stage `split_db_prepare`) | compares the **real** `data` with the baselines: finds a production that drifted from the files (hand edits, a half applied migration). Do not freeze while it reports a difference |

Any difference is an error. After the cutover the job no longer needs `migrations/legacy`: change it to run `flyway migrate` per folder on an empty database.

**Tools** (`scripts/split-db/`, one source, run on the Postgres host by `mm-ansible/playbooks/split-db.yml` or locally; they reach Postgres through `PSQL` and `PG_DUMP`, `OLD_DB` is the shared database, `DB_PREFIX` prefixes the target names):

- `dump-restore.sh` truncates the target tables (drops the baseline seed rows), loads `pg_dump --data-only --disable-triggers` of the tables of each prefix, copies the rows of `async_tasks` / `audit_outbox` whose `service` column is the service (it stops if rows belong to a service without a database), loads `audit_events` through its parent after creating the monthly partitions, then `setval`s every sequence.
- `verify.sh` compares the number of rows and an md5 of all rows of every table (`VERIFY_FAST=1`: counts only).
- `rehearsal.sh` (`make split-db-rehearsal` at the repository root) does it all on the local Postgres with `rehearsal_<service>` databases from a copy of `OLD_DB` (default `app`; `RESET=1`: empty legacy schema), then drops them (`KEEP=1` keeps them).

**Cutover** (per environment: dev, staging, production; details and rollback in `mm-deploy/README.md` and `mm-ansible/README.md`): create databases, roles and Secrets with mm-ansible (no downtime); run Flyway for the nine empty databases; announce, block (gatekeeper maintenance mode), stop every writer, `REVOKE CONNECT` on `data`, `dump-restore.sh`, `verify.sh`; merge the mm-deploy change (databases and Secrets of the services), smoke test with the bypass header, end the maintenance; keep `data` for a few days (a rollback loses what was written after the cutover), then drop `data` and `data-user-*`.

**Locally** the compose Postgres has the nine databases (created by the `dbinit` container, migrated by `flyway`, all as `postgres`); a volume from before the split still has `app`: `OLD_DB=app scripts/split-db/dump-restore.sh` copies its data.

## Configuration

The chart is configured under the `migration` key of the Application values (`valuesObject`), see `charts/db-migration/values.yaml` and the `migration-job` chart for every option. Flyway reads its settings from environment variables:

| Variable | Where | Description |
|---|---|---|
| `FLYWAY_URL` | `migration.config.data` | JDBC URL of the database of the service, for example `jdbc:postgresql://host:5432/finance` |
| `FLYWAY_LOCATIONS` | `migration.config.data` | `filesystem:/flyway/migrations/<service>` (the Dockerfile puts one folder per service) |
| `FLYWAY_CONNECT_RETRIES` | `migration.config.data` | connection retries before failing |
| `FLYWAY_USER`, `FLYWAY_PASSWORD` | `migration.secrets` | from a Secret (`secretName` + `key`) |

Job settings (`migration.backoffLimit`, `migration.ttlSecondsAfterFinished`, `migration.container.resources`, ...) have defaults in `charts/db-migration/values.yaml`.

## CI/CD

`.github/config/ci.yaml` is the contract (`language: sql`) and `.github/workflows/{pr,main,staging,production}.yml` call the reusable workflows of `huponx/actions` (`service-*.yml`):

| Flow | Trigger | Result |
|---|---|---|
| pr | pull request to `main` or `release*` | `flyway-lint`, build, Trivy scan, `helm lint`; nothing pushed |
| main | push to `main` | image and chart pushed (`1.YYYYMMDD.<run>-main-<sha7>`), deployment PR for `dev` in `mm-deploy` |
| staging | push to `release*` | pre-release `v<YYYY>.<MM>.N-release-<sha7>`, image and chart pushed, deployment PR for `staging` |
| production | release published | no build; verifies the image and chart of the release tag exist, deployment PR for `production` |

`N` only increases after the previous pre-release of the month was published; until then a new push changes only the short sha. Required secret: `BOT_TOKEN` (write access to `mm-deploy`) or a GitHub App (`DEPLOY_APP_ID`).

## Setup (one time)

Commands use the [GitHub CLI](https://cli.github.com) (`gh auth login` first, with admin rights on the repositories). Package visibility and access are set in the GitHub UI (package settings).

1. **Publish `huponx/actions`**: merge it and make sure a release exists and the floating `v1` tag points to it (the workflows use `huponx/actions/...@v1`); it must be a version that accepts `language: sql` and has `flyway-lint`. Other repositories must be allowed to use its workflows:

   ```bash
   gh release list -R huponx/actions --limit 3                     # a release must exist
   gh api repos/huponx/actions/git/ref/tags/v1 --jq .object.sha    # v1 must exist
   # private repo only: share the actions with the other repositories of the owner
   gh api -X PUT repos/huponx/actions/actions/permissions/access -f access_level=user
   ```

2. **Token for `mm-deploy`**: `GITHUB_TOKEN` cannot open PRs in another repository. Pick one:

   ```bash
   # a) PAT (fine-grained, repository huponx/mm-deploy: Contents and Pull requests write)
   gh secret set BOT_TOKEN -R huponx/db-migration                  # paste the token

   # b) GitHub App installed on mm-deploy (Contents and Pull requests write)
   gh variable set DEPLOY_APP_ID -R huponx/db-migration --body "<app id>"
   gh secret set DEPLOY_APP_PRIVATE_KEY -R huponx/db-migration < app-private-key.pem
   ```

   The App takes precedence when `DEPLOY_APP_ID` is set; without it `BOT_TOKEN` is used.

3. **Optional**: Slack notification of deployment PRs (set `slack-channel` in `ci.yaml`):

   ```bash
   gh secret set SLACK_WEBHOOK_URL -R huponx/db-migration
   ```

4. **Workflow permissions** (packages and the staging pre-release need write):

   ```bash
   gh api -X PUT repos/huponx/db-migration/actions/permissions/workflow \
     -f default_workflow_permissions=write -F can_approve_pull_request_reviews=false
   ```

5. **GHCR packages**: after the first `main` run the packages `db-migration` and `charts/db-migration` exist. Link each to the repository (package settings, "Manage Actions access", role Write) and give the ArgoCD clusters pull access (public, or an image pull secret and an OCI repository credential in each ArgoCD). `migration-job` 1.0.0 must be readable from `oci://ghcr.io/huponx/charts`.

   ```bash
   gh api "/user/packages?package_type=container" --jq '.[].name'   # list the packages (use /orgs/<org>/packages for an org)
   ```

6. **Branch ruleset** for `main` (PR required, squash only, required checks of the `pr` flow, no force push or deletion). Merge the workflows to `main` first, while `main` is unprotected: status checks only show up in the ruleset picker after they have run once. Save as `main-ruleset.json` and apply (the file is only an input, do not commit it):

   ```json
   {
     "name": "protect main",
     "target": "branch",
     "enforcement": "active",
     "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
     "rules": [
       { "type": "deletion" },
       { "type": "non_fast_forward" },
       { "type": "pull_request", "parameters": {
           "required_approving_review_count": 0, "dismiss_stale_reviews_on_push": false,
           "require_code_owner_review": false, "require_last_push_approval": false,
           "required_review_thread_resolution": false,
           "allowed_merge_methods": ["squash"] } },
       { "type": "required_status_checks", "parameters": {
           "strict_required_status_checks_policy": true,
           "required_status_checks": [
             { "context": "pr / contract" },
             { "context": "pr / lint-flyway" },
             { "context": "pr / build / build (db-migration)" },
             { "context": "baseline" }, ] } }
     ],
     "bypass_actors": []
   }
   ```

   ```bash
   REPO=huponx/db-migration
   gh api repos/$REPO/rulesets --method POST --input main-ruleset.json
   gh api repos/$REPO/rulesets --jq '.[] | {id, name, enforcement}'   # verify
   ```

   Or in the UI: Settings > Rules > Rulesets > New ruleset > Import a ruleset. The check names are `<caller job> / <reusable job>`; confirm them with `gh pr checks <pr>` after the first PR run. To change it later: `gh api repos/$REPO/rulesets/<id> --method PUT --input main-ruleset.json`. Rulesets on a private repo need a paid GitHub plan.

   Second ruleset for `release*`: a merge into it creates a staging pre-release, so it needs a PR with the same checks as `main` (the `pr` flow also runs on PRs into `release*`), and no force push or deletion. Save as `release-ruleset.json` and apply the same way (`gh api repos/$REPO/rulesets --method POST --input release-ruleset.json`):

   ```json
   {
     "name": "protect release branches",
     "target": "branch",
     "enforcement": "active",
     "conditions": { "ref_name": { "include": ["refs/heads/release*"], "exclude": [] } },
     "rules": [
       { "type": "deletion" },
       { "type": "non_fast_forward" },
       { "type": "pull_request", "parameters": {
           "required_approving_review_count": 0, "dismiss_stale_reviews_on_push": false,
           "require_code_owner_review": false, "require_last_push_approval": false,
           "required_review_thread_resolution": false,
           "allowed_merge_methods": ["merge", "squash"] } },
       { "type": "required_status_checks", "parameters": {
           "strict_required_status_checks_policy": false,
           "required_status_checks": [
             { "context": "pr / contract" },
             { "context": "pr / lint-flyway" },
             { "context": "pr / build / build (db-migration)" },
             { "context": "baseline" }, ] } }
     ],
     "bypass_actors": []
   }
   ```

   To update the existing ruleset: `gh api repos/$REPO/rulesets --jq '.[] | {id, name}'`, then `gh api repos/$REPO/rulesets/<id> --method PUT --input release-ruleset.json`. The ruleset applies to every `release*` branch, so create the first one (for example `release`) from `main` before applying it, or push it while the ruleset is not yet active.

7. **`mm-deploy`**:

   ```bash
   gh repo edit huponx/mm-deploy --enable-auto-merge --delete-branch-on-merge
   gh label create automerge -R huponx/mm-deploy --color 0E8A16 --description "Merge automatically when checks pass" || true
   ```

   - required checks on `main`: `ci`, `diff`, `cve`, `pr-title`;
   - each ArgoCD (one per environment) has a root app with `path: applications/<env>`;
   - `applications/{dev,staging,production}/db-migration.yaml` exist with sample values: set the real database host, database name and Secret names, and replace the sample `targetRevision` with the published version; later versions come from the deployment PRs.

8. **Environments**: staging and production are `enabled: false` in `.github/config/ci.yaml`; remove that line once their ArgoCD and `applications/<env>` exist. For production add `reviewers` and keep `automerge` off.

9. **Verify**:

   ```bash
   gh secret list -R huponx/db-migration && gh variable list -R huponx/db-migration
   # merge a PR into main, then follow the run
   gh run list -R huponx/db-migration --workflow main.yml --limit 1
   gh run watch -R huponx/db-migration
   gh pr list -R huponx/mm-deploy --label automerge                 # the dev deployment PR
   ```

## Local database for migrations

`docker-compose.yml` here (and `make up`, `make migrate`, `make psql`) starts only Postgres and Flyway, to write and try migrations. The whole local system (Postgres, Flyway, Redis) is started from the root `docker-compose.yml` (`make db` / `make up` at the repo root). Both publish port 5432, so run only one of them at a time.
