# Task 6: Tenant model (lifecycle and settings)

Rebuilt from `packages/db-schema/README.md` ("Tenant lifecycle & configuration") and migration `0014`. Owner decision: ACCEPT / REJECT / CHANGE: ______

| ID | Requirement | Check | Needs | Source |
|---|---|---|---|---|
| T06-01 | `tenants.status` is `TEXT NOT NULL DEFAULT 'active'` and is limited to `active` or `suspended` | `job:db-tenant-status` | PG | 0014, README |
| T06-02 | `tenants.retention_policy` is `JSONB NOT NULL DEFAULT '{}'` | `job:db-tenant-retention` | PG | 0014, README |
| T06-03 | 0014 is additive: `0002_create_tenants.sql` is unchanged, and RLS on `tenants` still governs the new columns | `job:db-rls-enabled-11`; `review` | PG | README |
| T06-04 | Only the two lifecycle states the EDD evidences were added (no `pending`/`deleted`, no `suspended_at`) | `review` | — | README |
