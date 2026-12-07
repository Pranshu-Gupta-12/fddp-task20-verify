# START HERE — FDDP Task 20 real-infrastructure verification (NS-81 to NS-86)

This package produces the **only** evidence that counts for NS-81 to NS-85.
It also re-runs Task 19 AE-55 on the Task 20 checkpoint, which NS-86 requires.

It runs on a **disposable** machine or CI runner with Docker. It never
touches shared or production infrastructure, and it has no parameter for one.

Until NS-86 PASSES and the owner has reviewed the sanitized evidence,
Task 20 stays **implemented; pending external verification**.

## You need

- **Docker:** Linux, macOS or Windows 11 with Docker Engine 24 or later and Docker Compose 2.24.4 or later. Docker Desktop 4.28 or later works.
- **Network:** outbound access to Docker Hub and the Go and PyPI module mirrors, **during `build` only**.
- **Resources:** 8 GB of RAM for Docker and about 15 GB of free disk.
- **No leftovers:** no existing `fddp-*` containers, and no `fddp-ae20` or `fddp-ns20` volumes.
- **Nothing else.** You do not need Go, Python or psql on the host.

## Three commands

```bash
# Linux / macOS / CI
unzip FDDP_Task20_Real_Infra_Run_Package_r2.zip && cd FDDP_Task20_Real_Infra_Run_Package
sha256sum -c SHA256SUMS.txt                 # macOS: shasum -a 256 -c SHA256SUMS.txt
bash run-task20-verification.sh preflight   # read-only checks
bash run-task20-verification.sh all         # build, Run A, Run B, summary; each stack is removed with down -v
# optional AE-79 (never part of NS-86):  INCLUDE_AE79=1 bash run-task20-verification.sh all
# if a run was interrupted:              bash run-task20-verification.sh down
```

```powershell
# Windows (Docker Desktop, Linux containers)
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\run-task20-verification.ps1 -Step Preflight
.\run-task20-verification.ps1                # All
```

Expect about 10–20 minutes for the build, about 10 minutes for Run A, and
10–15 minutes for Run B.

## What happens

1. **Run A** — a fresh, internal-only stack `fddp-ae20` (postgres, timescaledb, kafka). The **unchanged** Task 19 alert-engine kit runs AE-65 to AE-68 against the Task 20 checkpoint, which gives AE-55. Then the stack is removed (`down -v`).
2. **Run B** — a fresh, internal-only stack `fddp-ns20` (postgres, kafka, mailpit). The Task 20 kit runs:
   - NS-84 (real HTTPS receiver);
   - NS-85 (real SMTP sink with STARTTLS);
   - NS-81 (real `alerts.triggered` → router → real `notifications.dispatch`);
   - NS-82 (worker restarts, graceful and SIGKILL);
   - NS-83 (broker outage);
   - S-1 to S-6 (supplementary).

   NS-86 is then computed from Run B and Run A, and the stack is removed.

## Where the results are

`results/runs/<UTC timestamp>/` contains:

- `SUMMARY.md` and `summary.json` — NS-86, NS-81 to NS-85 with every sub-check, AE-55, the optional AE-79 and S-1 to S-6;
- `run-a/` and `run-b/` — `container-out/`, `console.log`, `versions.txt` and the service-control log;
- `run-record.txt`.

The launcher exits with:

| Code | Meaning |
|---|---|
| 0 | NS-86 PASS |
| 1 | A criterion FAILED |
| 2 | NOT RUN |
| 3 | The launcher stopped before or during setup |

Fill in `results/RESULTS_TEMPLATE.md` and send it to the owner together with the run folder.

Details, troubleshooting and cleanup are in `RUNBOOK.md`. File purposes and hashes are in `PACKAGE_MANIFEST.md` and `SHA256SUMS.txt`.
