# r79 changelog (2026-12-24)

Built from r78 (checkpoint `bbd44a38…4cd4`) by `build_r79.py`. New checkpoint `50b305d9aed3f035843e4f22ae69c6b162869410471a15c5a44072b80678d4f1`; tree 784 -> 783 files; changed 53, added 0, removed 1, new dirs 0. The verification kits are unchanged.

**Why:** the owner found the picture at the top "too much AI made" and the texts too long, and still saw UTC. The list of changes was approved before the work.

## Site

- The graph picture is gone from the first page and from the top of every page (`DriftArt.tsx` removed). The real charts stay.
- First page: a short heading, Sign in and Create account, one line for invited people, and one line each for Drift, Accuracy, Alerts and Repair.
- One short, formal line per page. Long explanations, IDs and technical words inside the pages are cut; labels and messages are rewritten in the same style.
- The header shows the role by name and no tenant ID. Alerts show the model's name instead of an ID.
- Dates read "24 Dec, 6:04 pm". One line at the foot says that times are Indian Standard Time and that a day begins at 5:30 am.
- Accuracy charts no longer carry the note "(recalculated)"; it is only for drift results of a batch run.

## Indian time outside the site

- Downloaded CSV files give times with their offset (`2026-10-01T05:30:00+05:30`). Columns, order and rows are unchanged.
- Data-drift alert e-mails: "Occurred at: 19 Dec 2026, 5:30 am IST". Webhook, Slack and PagerDuty messages are unchanged.

No API, database, permission or sign-in change.

**Harness** (verification repository): the uncommitted r78 edits, and the wording of T24-09 (no tenant ID in the header). 641 rows as before.

## Local verification (2026-12-24)

- Page tests 186 of 186, types, production build; docs lint 0 errors; structure 113 of 113.
- Go: the export unit tests and the e-mail wording test pass. `TestWorkerStartupFailsClosed` cannot run on Windows (it starts a program without `.exe`), as before.
- Looked at with made-up data: the first page and all six pages in light, all six pages in dark; at phone size the first page, Drift and Alerts, and no page is wider than the screen.
- **Not run here:** the export tests on a real database and through the gateway (their expected times were changed), Docker, and the Keycloak form.

## Expected in the next run

Quick test `demo-e2e`: 21 steps, 0 failed. Full run: 641 rows, 0 FAIL.
