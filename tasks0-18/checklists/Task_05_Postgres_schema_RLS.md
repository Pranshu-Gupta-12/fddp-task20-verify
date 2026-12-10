# Task 5: PostgreSQL schema, migrations and Row-Level Security (EDD §15.2, §28)

Rebuilt from `packages/db-schema/README.md`, `migrate.sh` and migrations `0001`–`0013`.
The `db-*` steps are SQL checks the CI job runs against a fresh Postgres 16. Owner decision: ACCEPT (2026-12-10, review pack R-62)

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T05-01 | `migrate.sh` applies every migration in order to an empty database and exits 0 | `job:db-migrate-all` | PG | migrate.sh |
| T05-02 | Re-running `migrate.sh` is safe: applied migrations are skipped, exit 0, no schema change | `job:db-migrate-rerun` | PG | migrate.sh |
| T05-03 | The 11 EDD §15.2 tables exist: tenants, users, models, model_versions, baselines, alert_rules, alerts, notification_channels, api_keys, audit_log_pointers, usage_counters | `job:db-11-tables` | PG | README "Schema" |
| T05-04 | `tenant_id` is denormalized onto model_versions, baselines, alert_rules and alerts, as documented | `job:db-tenant-id-columns` | PG | README "Denormalized tenant_id" |
| T05-05 | RLS is enabled on all 11 tables, each with a `tenant_isolation` policy on `app.tenant_id` (tenants uses `id`) | `job:db-rls-enabled-11` | PG | 0013, README |
| T05-06 | RLS isolates tenants for the app role: with `app.tenant_id` = A only A's rows are visible; with no setting, no rows; writing B's `tenant_id` while set to A is rejected | `job:db-rls-isolation` | PG | 0013, README "Security model" |
| T05-07 | The `fddp_app` role exists, has DML grants only, and does not bypass RLS | `job:db-app-role` | PG | 0013 |
| T05-08 | No speculative columns were added (the "Known gaps" list is accurate) | `review` | — | README "Known gaps" |
| T05-09 | The README's security model and assumptions still match how services connect today (written before auth existed) | `review` | — | README "Security model" |
