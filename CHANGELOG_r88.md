# r88 (2026-12-30)

**What the first real runs of r87 found, and what a search through all its files found after them.**
Runs 21 to 24 of `fddp-quick-test` all tested r87 (`online-e2e`: 21 and 23, `demo-e2e`: 22 and 24).
`fddp-task20-real-infra` has not run with r87 yet; it would have stopped at once.

## Would have failed every time

- **The full run stopped at Preflight.** Both launchers expected the old checksum of the storage
  program's build file (`tools/local-dev-stack/minio/Dockerfile`), which r87 changed. The build
  script now compares every checksum that a launcher expects with the real file.
- **The accounts test could not register anybody.** It set sign-in up twice, and the second time
  switched e-mail confirmation back on. Both times use the same settings now.
- **The front door answered 502** to a request that came 65 seconds after the last one. Caddy kept
  an unused connection for 2 minutes, but the gateway starts to end one after 60 seconds and loses
  what arrives about 5 seconds later. The Models page waits 65 seconds after a file, so on a quiet
  site this hit its users too. The storage ends one after 30 seconds. Now Caddy gives it up after
  10. A new test showed the error first.
- `online-company` asked for the PSI of a text input. PSI is for numbers; it asks for the
  Jensen-Shannon divergence now.
- `demo-delete` and `online-delete-workspace` asked `/auth/session` whether a deleted person is
  locked out. That address only says who has signed in, and the gateway trusts a sign-in for up
  to 4 minutes before it asks again. Data is refused at once, so both ask for data now.
- `online-cleaning` expected one stored file; the storage keeps a file that was sent in parts
  beside its description, so there can be two.
- One line of `site` is written so that ShellCheck reads it as Bash does. It refuses the same.

## Failed by chance

- **Port 443 was taken (run 23).** Some of GitHub's computers have a program of their own on
  127.0.0.2:443 (github.com/actions/runner-images/issues/15496). The test opens the front door on
  the two addresses that it uses, and writes down who holds the ports before. That the site's own
  file opens all addresses stays a test of `infra/single-server`.
- A download that breaks off is tried once more by `site`.
- The sign-in set-up starts again when a connection breaks off, up to three times.
- A restore waits until the new queue knows its topics. It asked only once.
- A file that disappears while a test lists the stored files is no longer an error.
- After a restart of Docker the test waits until the site is well three times in a row.

## Wrong on the site

- When Docker cannot start a part, `site` names that part and shows Docker's own reason. In run
  23 it blamed the sign-in set-up instead.
- A backup leaves out the short-lived notes about which workspace a running request belongs to.
  On another server an old note could have refused a new request.
- A backup needs room for two copies of the databases, and says so when there is too little.
- When sign-in does not answer, a service prints one line instead of a whole web page.
- The privacy page no longer says "This is a demo on your own computer" when its facts could not
  be read. It says "The service could not be reached. Please try again."
- The sign-in page no longer says that somebody "received the invitation": no e-mail is sent.
- Alert addresses show the right reason after too many requests of a workspace.
- The demo's guide says that a repaired version needs the nightly job, or uploaded normal data.

## In the tests

- When something is not as it was, `same` shows what differs, not the first part of everything.

## Left as it is, on purpose

- The gateway can, very rarely, send a request into a connection that a service is just closing.
- Three Python packages and the storage program's source have no fixed version.
- **Times:** the program's day changes at 5:30 in the morning in India. Five scripts of the full
  run fail when that happens while they run (`rolling-regression`, `backfill`, `concept`,
  `concept-alert`, `e2e-chain`), and the nightly backup is made at 3:00. So no run between 2:00
  and 5:30, and none under way on 1 January at 5:30, when a new month begins.

The steps after `online-company` need its workspace, so in run 21 most of them stopped at once.
They run for the first time now.

Expected, as in r87: 727 rows, 0 FAIL.
