results/runs/ — one folder per launcher invocation, named by UTC time
(for example 20261022T091500Z). Created by run-task20-verification.sh / .ps1.

  SUMMARY.md, summary.json   NS-86, NS-81..NS-85 (+ sub-checks), AE-55, AE-79 (optional), S-1..S-6
  run-record.txt             the docker commands the launcher ran (names only, never values)
  run-a/                     Run A (fddp-ae20): versions.txt, console.log, service-control-host.log,
                             container-out/ (steps.tsv, alert-engine-kit/, summary.md|json, sanitize-report.txt)
  run-b/                     Run B (fddp-ns20): versions.txt, console.log, service-control-host.log,
                             mailpit-container.log, container-out/ (steps.tsv, notification-kit/,
                             summary.md|json, sanitize-report.txt)

Everything here was sanitized inside the runner (sanitize.py) and re-checked
by the launcher. Review SUMMARY.md before sharing; send the whole folder to
the owner with results/RESULTS_TEMPLATE.md filled in. Kit self-test output is
never placed here and is never evidence.
