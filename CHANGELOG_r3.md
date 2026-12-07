# FDDP Task 20 real-infrastructure run package — r3 changelog

**Date:** 2026-12-07
**Built from:** r2, `FDDP_Task20_Real_Infra_Run_Package_r2.zip`, SHA-256 `00b091856d822447db45bf9ce720e250d33f6a22ea4f4926e4d1c9d073ca5bec`. All 26 r2 entries were verified before building.
**Built by:** Claude Code on the owner's laptop, at the owner's request. This was not done by the original authoring session.
**Status:** Tasks 19 and 20 remain **implemented; pending external verification**. r3 has not been executed yet.

## Why r3 exists

r2 failed on its first real run (GitHub-hosted ubuntu-latest, 2026-12-07) at `Dockerfile:73` (`warm-build.sh`):

```
../../packages/rbac-policy/policy.go:29:2: git init --bare in /opt/fddp/go/pkg/mod/cache/vcs/...: exec: "git": executable file not found in $PATH
```

The cause was that every checkpoint `go.mod` that uses YAML contained

```
replace gopkg.in/yaml.v3 => github.com/go-yaml/yaml v3.0.1+incompatible
```

That is not a valid module version. proxy.golang.org answers: *"invalid version: module contains a go.mod file, so module path must match major version"*. The authoring sandbox could not reach `gopkg.in`, and it never built the image (it had no Docker daemon), so the problem was never seen there. Adding `git` would not have fixed it.

## What changed

### 1. Module resolution (the fix)
- **Checkpoint ZIP:** 14 `go.mod` files. The one `replace gopkg.in/yaml.v3 …` line was replaced by a 3-line comment explaining its removal. The other `replace` lines are unchanged and all resolve on proxy.golang.org.
- **Checkpoint ZIP:** 13 `go.sum` files. The two lines
  `github.com/go-yaml/yaml v3.0.1+incompatible h1:8i5pkxs8…` and `…/go.mod h1:K4uyk7z7…`
  were swapped in place for
  `gopkg.in/yaml.v3 v3.0.1 h1:fxVm/GzAzEWqLHuvctI91KS9hhNmmWOoWu0XTYJS7CA=` and
  `gopkg.in/yaml.v3 v3.0.1/go.mod h1:K4uyk7z7BCEPqu6E+C64Yfv1cQ7kz7rIZviUmN+EgEM=`.
  The values come from sum.golang.org. The `/go.mod` hash is identical to before, because the go.mod content is the same. `workers/archival-worker` has no YAML lines in its `go.sum`, so only its `go.mod` changed.
- **The same `replace` line was removed from three kit templates:**
  - the alert-engine kit's `tools/go.mod.in`;
  - the audit kit's `tools/go.mod.tmpl`;
  - the NS kit's `tools/go.mod.in`.
- **Nothing else in the checkpoint changed.**
  - No Go, SQL, Python or TypeScript source was touched.
  - 495 ZIP entries are kept in the same order, with the same timestamps, permissions and compression method.
  - The tree is still 415 files.

### 2. Minor kit fixes (no gate is affected)
- **`verify-notification-real-infra.sh`, final snapshot:** the query changed from `GROUP BY 1` to `GROUP BY channel_type, status, last_result_code`. PostgreSQL rejected the old form (an aggregate inside the grouped expression), so `db-dispatch-status.txt` was never produced.
- **Same script, NS-82.3 / NS-82.4 waits (3 places):** these no longer pass `PGPASSWORD='<admin password>'` inside a `bash -c` command line. They now use the script's existing `q` helper through `qeq`, plus a new `qge`, which put the password in the environment only. The SQL and the conditions are unchanged.
- **`runner/service-control.sh`:** the header comments now describe Task 20. The `AE19_*` variable names are unchanged, because the runner and the kits use them.
- **Not changed:** `nskit gen-pki` still writes `mailpit.key` with mode 0644 on the throwaway TLS volume. Tightening it could stop Mailpit, whose user we cannot confirm, from reading its key.

### 3. Re-pinned hashes

| File | r2 SHA-256 | r3 SHA-256 |
|---|---|---|
| `inputs/feature-drift-platform-task20-a2-applied-pending-verification.zip` | `4e5ec0411a5e752b6dfecd8bbf48e0763bcc533b1163286090d2955f5580ea81` | `d4bf0744afc4377e280b84cc691a6bca60cb919149b461a6c09f2071039a2b74` |
| `inputs/alert-engine-real-infra-verification-kit.zip` | `cfd5de50ebe3c05d6d61d533378642f1236149be5664efc39992a69a2aa71d46` | `5834299fdea28d3a09321c7e3b5a699ae8d71ed44e83ceab4bcef50ed63b381d` |
| `inputs/audit-real-infra-verification-kit.zip` | `5adc8908db461ab507fe686395a9e922b22e9b7cb4e96abc2cba8cfb340f028d` | `ab4ccd296824839c2a7633989130bc28849d246035f8de2b02af7c412447abcc` |

The new values were written into:
- `runner/expected-inputs.sha256`;
- both launchers (`run-task20-verification.sh` and `.ps1`);
- `runner/summarize.py`;
- `PACKAGE_MANIFEST.md`, which also has a new r3 note at the top;
- `RUNBOOK.md`, in its short form.

`runner/checkpoint-tree.sha256` has 27 entries updated. `SHA256SUMS.txt` was regenerated in the same order and format.

**Left as historical records (not edited):**
- `SELF_TEST_RESULTS.txt`, which describes the r2 self-test;
- every other mention of "r2" in prose.

### Package files changed (13 of 26, plus `SHA256SUMS.txt`)
- `PACKAGE_MANIFEST.md`
- `RUNBOOK.md`
- the three `inputs/*.zip`
- `kit/…/tools/go.mod.in`
- `kit/…/verify-notification-real-infra.sh`
- `run-task20-verification.ps1`
- `run-task20-verification.sh`
- `runner/checkpoint-tree.sha256`
- `runner/expected-inputs.sha256`
- `runner/service-control.sh`
- `runner/summarize.py`

## Checks done before release (on the laptop, without Docker or Go)
- `sha256sum -c SHA256SUMS.txt`: 26/26 OK.
- The Dockerfile's own checks, reproduced:
  - the `runner/` + `kit/` subset of `SHA256SUMS.txt`: OK;
  - `expected-inputs.sha256`: 3/3 OK;
  - no CRLF in `runner/` or `kit/`;
  - the extracted checkpoint matches `checkpoint-tree.sha256` (415/415, count equal).
- No active `replace gopkg.in/yaml.v3` line remains anywhere: package, checkpoint or kits.
- `bash -n` passes on the edited scripts.
- A full r2 → r3 diff shows only the changes listed above.

**Not verifiable here:** an actual `go build` and the full run. No Go toolchain or Docker is installed on the laptop. The GitHub Actions run is the first real build of r3.

## Same defect elsewhere (not fixed in r3)
- The Task 18 snapshot (`FDDP_Tasks_0-18_Combined_Source.zip`) has the same `replace` line in 11 `go.mod` files.
- The Task 21 package has it in 14.

Both need the same change before they are built outside the authoring sandbox.
