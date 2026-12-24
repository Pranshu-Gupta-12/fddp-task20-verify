# r78 changelog (2026-12-24)

Built from r77 (checkpoint `ba2a4a0b…9972`) by `build_r78.py`. New checkpoint `bbd44a385823b55c5dc5ff8fa0c2ea5941f3f63ff439de6840a509be3b1c4cd4`, 784 files: 40 changed, 5 added. The verification kits are unchanged.

**Why:** the owner asked for Indian times instead of UTC, for a dark mode button, and for a demo in which the model with the drift warning can be repaired.

## Site

- All times are shown in IST. A day of the platform still runs from midnight to midnight UTC, which is 5:30 am to 5:30 am IST; the pages say so. Downloaded CSV files keep UTC times, and the page says that too.
- "Dark mode" / "Light mode" button in the header and on the first page; an icon alone up to 1180 pixels wide. Light until pressed.
- The choice, the word `dark` or `light`, is kept in the browser. Until now the site kept nothing there; the source guard allows exactly this one read and write (`src/lib/theme.ts`).
- The header fits at every width with a long user name.

## Demo

- `sample-card-fraud` gets an hour of each of seven earlier days, and its normal data moves to nine days back. Before, it had answers from 3 days only, and a repair needs 5.
- After the normal data there is a kind of fraud that the model does not know. Before, its wrong answers were random, so no new model could have been better.
- More than one sample can be repaired as before; nothing changed in the platform itself: no service, worker, database or API change.

**Harness** (verification repository): `demo-repair` starts at the open alert and repairs that model first; "not enough days" is now shown with three days of it. Wording of T32-06, T39D-07, T39E-09 and T43-13. 641 rows as before.

## Local verification (2026-12-24)

- Page tests 186 of 186, types, production build; seeder tests, vet and format; docs lint; structure 113 of 113; every checklist reference to a page or seeder test finds a test.
- The real sample data through the real drift engine: amount at most 0.147 before the change and at least 0.820 in the last 3 hours (limit 0.2); account age at most 0.139.
- The real repair worker on PostgreSQL 17: `sample-card-fraud` macro F1 0.826 → 0.870 on 15,840 unseen rows; three days: `not_enough_days`; the three other samples are repaired as in r77.
- **Not run here:** Docker, so not the demo as a whole. The sign-in form (Keycloak) stays light and was not seen.

## Expected in the next run

Quick test `demo-e2e`: 21 steps, 0 failed. Full run: 641 rows, 0 FAIL.
