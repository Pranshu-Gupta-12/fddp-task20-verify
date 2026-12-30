# r89 (2026-12-30)

**One test of the online version no longer disturbs another.** With r88 the demo test (run 27)
and the part `use` of the online test (run 28) were green. In the part `backup` 23 of 24 steps
were green, among them every backup, every restore and the move to a new server.

- `backup-own-tests` was red: 1 of the 103 tests of `infra/single-server` failed. A new test of
  r88 (`test_a_connection_that_breaks_off_is_no_end`) wrote into the same list as an older one
  (`test_goes_on_as_soon_as_it_answers`), which then read the wrong entries. Now every stand-in
  for the sign-in service has a list of its own.
- It was not seen before the push, because there every test ran in a program of its own. GitHub
  runs all of them in one program, and before a push they run like that from now on.

Only `infra/single-server/tests/test_setup_realm.py` is changed. The site, the demo and all other
tests are as in r88.

Expected, as in r88: 727 rows, 0 FAIL.
