# r7 — fixes from the Tasks 0–18 code review (2026-12-09)

Built from r6 by `build_r7.py`. Product checkpoint `e5acee57…bd5a` →
`1162885f…e778` (417 → 431 files: 42 changed, 14 added). The compose file
changed (Kafka), so `COMPOSE_SHA` is re-pinned: `522dd01f…` → `878eb5c6…`.
Kits, runner logic and the MinIO Dockerfile are unchanged.

Nothing was compiled locally (no Go on the laptop); run 7 is the test.

| # | Task | Ticket | Fix |
|---|---|---|---|
| 1 | 2 | `go.yml` ignored `workers/archival-worker/**` (and `packages/notification-delivery/**`) | Both added to the push and pull-request path filters |
| 2 | 2 | `schema-contracts.yml` used `find -exec … \;`, which hides failures | protoc and openapi-spec-validator run in loops that fail the step |
| 3 | 2 | Migrations and `validate_policy.py` never ran in CI | New `db-schema.yml`: OLTP and TimescaleDB migrations apply, a re-run applies nothing, RBAC policy validates |
| 4 | 2 | Stale comments in `go.yml` and `node-sdk.yml` | Updated |
| 5 | 3 | Kafka unreachable from the host (T03-06, R-19) | Host port maps to the `PLAINTEXT_HOST` listener (29092), advertised as `localhost:9092`; in-network `kafka:9092` unchanged. READMEs updated |
| 6 | 5 | `migrate.sh` was not transactional | `psql --single-transaction` with the bookkeeping insert, as `timeseries/migrate.sh` |
| 7 | 5 | No tenant-consistent foreign keys | Migration 0021: `UNIQUE (tenant_id, id)` on parents, composite foreign keys on six child tables |
| 8 | 5 | `users.sso_subject` unique across all tenants | 0021: `UNIQUE (tenant_id, sso_subject)` |
| 9 | 6 | `tenants.status` never enforced | 0021: `lookup_api_key_by_hash` returns keys of active tenants only; new `authmiddleware.RequireActiveTenant` (30 s cache, fails closed) wired into model-registry, baseline, alert-rule, ingestion and query services. **`retention_policy` is not enforced yet — needs a decision (format and owner)** |
| 10 | 7 | `policy.go` silently accepted renamed keys | Decoder with `KnownFields(true)`, version must be 1, grants required; test added |
| 11 | 9 | Unknown API keys hit Postgres every time | Negative cache entry, 30 s (never longer than the key TTL); lookup errors not cached |
| 12 | 11 | No request body limit in model registry | 1 MiB `MaxBytesReader` on every JSON body |
| 13 | 11 | Bare `http.ListenAndServe` | Read/write/idle timeouts and graceful shutdown |
| 14 | 11/12/14 | DSN built with `fmt.Sprintf` | `net/url` with `url.UserPassword`; round-trip test in each service |
| 15 | 11 | Registry accepted schemas ingestion can't use | `feature_schema` / `prediction_schema` must map names to `number`, `string`, `boolean`, `number-array` (400 otherwise). OpenAPI unchanged |
| 16 | 12 | Ingestion ignored API-key scopes | Key must carry `ingest`, else 403 |
| 17 | 12 | Deprecated versions still accepted predictions | 400 for `deprecated`; status cached with the schema (cache key v2) |
| 18 | 13 | Archival memory unbounded across tenants/dates | `ARCHIVE_MAX_BUFFERED_EVENTS` (default 100,000) flushes all buffers when reached |
| 19 | 14 | Upper-case model id → 404 on baseline create | `strings.EqualFold`; integration test added |
| 20 | 14/16 | `computed_stats` never filled, so the stream worker skips every window | **Not fixed — needs a decision**: computing baseline statistics is a new feature (who computes them, from what data, which bin edges) |
| 21 | 14 | `reference_pointer` could name another tenant's archive | A `tenant_id=` key segment must be the caller's tenant (400 otherwise) |
| 22 | 18/18a | Credential-like user text gave 500 | `audit.ErrSensitiveContent` (also `ErrInvalidEvent`); model-registry, baseline and alert-rule answer 400 without echoing the text. Two integration tests updated from 500 to 400 |

Harness: checklist row T03-06 now describes the fix (both checklist copies, lint 0 errors).
