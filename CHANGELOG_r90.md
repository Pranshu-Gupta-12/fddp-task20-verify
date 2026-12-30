# r90 (2026-12-30)

**The gateway no longer sends a request into a connection that a program is just closing.** Full
run #82 of r89 was green in `verify`, `load`, `demo` and both online parts. In `tasks-0-18` 5 of
727 rows failed, all from one step, `apikeys-e2e`.

- **What went wrong:** `revoke: 503 upstream connect error … connection termination`. Every
  program ends a connection that nobody has used for 60 seconds (`IdleTimeout`). Envoy had no
  limit of its own for that side, so its standard of one hour counted. The test waits for the
  one-minute window of a rotated key, and its next request came 60.003 seconds after the last one:
  into a connection that the RBAC service was just closing.
- **It was luck before:** in all 22 earlier full runs with this test the same request came after
  59.992 to 60.006 seconds. The gap was known, but estimated as one request in 100,000 and left.
  On the site it could hit any click a minute after the last one.
- **Now:** Envoy ends an unused connection to a program after 30 seconds, before the program does
  (`apps/api-gateway/envoy/envoy.yaml`, all 11 clusters). The auth service does the same with its
  connection to the RBAC service, which it asks at every sign-in (`apps/api-gateway/accounts.go`).
- **Tests:** `TestEnvoyConfig_EndsUnusedConnectionsFirst` compares every cluster with the shortest
  `IdleTimeout` in the programs' code, and `TestAccounts_EndsUnusedConnectionsFirst` does it for
  the sign-in call. Both failed before the change. A replay with a real server and the programs'
  settings lost 87 of 600 requests at the 60-second mark before, and none after.

Nothing else is changed. `apikeys-e2e` still waits the same minute, so every run checks this moment.

Expected: 727 rows, 0 FAIL.
