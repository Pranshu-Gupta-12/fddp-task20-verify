# r87 (2026-12-29)

**Task 47: the site online, on one server** (ADR-0041; `infra/single-server`). Everything but
going online itself: that needs the owner's server, web address and mail account.

New in the platform:

- One command, `infra/single-server/site`, checks the settings, starts, updates and stops the
  site, sends a test e-mail, deletes a workspace, makes a backup and brings one back.
- https for the site and its sign-in pages. Nothing else can be reached from outside.
- Sign-up with real e-mails, password rules, limits against misuse, a privacy page, clearer
  alert e-mails (migration `0044`), and old data and unconfirmed accounts are deleted.
- An encrypted backup every night, read back before it counts and kept for four weeks. The
  restore checks a backup before it changes anything, and also works on a new server.
- Health shows how full the disk is and when the last backup was made, and warns about both.
- The demo now stores correct answers that are sent later. It never did before.

New in the tests:

- `online-e2e.sh` with `online_e2e.py` (job `online`; quick test `online-e2e`): the real online
  version on GitHub's ARM computers, the kind of processor of the free server. Part `use`
  (34 steps): visitors, a company and the operator use the site, a program attacks it, and the
  server is updated, stopped and restarted. Part `backup` (24 steps): backups while the site is
  used, a restore, a storage place outside, and the move to an empty server.
- `demo-delete` in `demo-e2e`: a workspace is deleted while its predictions are on their way.
- Checklist `Task_47_Online_version.md`, 27 rows.
- The notification kit reads the new texts of the e-mails and is as strict as before.

Corrected on the way: `.dockerignore` left out the folder of the online version, so its images
could not be built.

Expected: 727 rows, 0 FAIL. A run of `online-e2e` that crosses 5:30 in the morning in India
(00:00 UTC) can fail without a mistake, because the programs' day changes.
