# r84 changelog (2026-12-25)

Built from r83 (checkpoint `e9311515…2b10`) by `build_r84.py`. New checkpoint `47218b86d79bc680b0e63a5982b80ff64a168d862f41312787f5b7b6fde85ef4`; tree 826 files; changed 4, added 0, removed 0. The verification kits are unchanged.

**Why (Task 41):** full run #78 failed three demo steps (`demo-kept`, `demo-limits`, `demo-settings`) with `GET /v1/models: 503 no healthy upstream`. Envoy started before `model-registry-service` had its name on the network. Envoy looks a name up again only 5 seconds after a miss (`dns_refresh_rate`), and "The demo is ready" was printed 3 seconds after the start. A visitor could have met the same error. The order was left to chance since r74.

## The demo (`tools/local-dev-stack`)

- `docker-compose.demo.yml`: `envoy` starts after the eight services it forwards to. The two of `--profile full` (activity log, usage) are left out: the site has no page for them, and a dependency on a part that is off needs a newer Compose.
- `demo/seeder`: "The demo is ready" also waits until all eight take connections (`DEMO_SERVICES`).

The gateway's own configuration, the services, the database and the site do not change.

**Harness** (verification repository, `harness-start-order.patch`): `demo-config` fails when a service behind the gateway is missing from either list.

## Local verification (2026-12-25)

- The new test and the new check were watched failing on r83 first; both pass now, with all tests of the demo's program. The check catches both planted mistakes. The start order has no circle.
- **Not run here:** the demo in Docker.

## Expected in the next run

Full run: 682 rows, 0 FAIL; the demo part: 25 steps, 0 failed.
