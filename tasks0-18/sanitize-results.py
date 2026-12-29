"""sanitize-results.py <out-dir> <upload-dir> <repo-dir>

R-77 for the Tasks 0-18 job (r12): a run's results are packaged or shared
only if its sanitizer report exists and flags nothing.

1. Copies exactly what the workflow uploads (RESULTS.md, results.json,
   steps.tsv, logs/, go/, py/, ts/) from <out-dir> into a new <upload-dir>.
   The workflow uploads <upload-dir> only, so what is shared is what was
   sanitized.
2. Runs the Task 20 package's own runner/sanitize.py on <upload-dir> with
   every password value this job uses:
     - each *_local_only value in the harness scripts (tasks0-18/*.sh) and in
       the repository's dev stack (tools/local-dev-stack);
     - the e2e chain's per-run API key (<out-dir>/work/e2e/.api-key).
   Values are passed by environment variable name; they are never printed.
3. Re-checks every file sanitize.py flagged. A flagged line is excused only if
   it matches an entry of KNOWN_TEST_FIXTURES exactly (file, test, fake value)
   and nothing credential-like is left on it once that fake value is removed.
   Each excused line is listed in the report.

Writes <upload-dir>/sanitize-report.txt. Its last line is the summary, in the
Task 20 format: "... N file(s) flagged for review". Exit 0 when the report was
written (flags or not), 1 on error.
"""

import importlib.util
import os
import re
import shutil
import subprocess
import sys

UPLOAD_FILES = ("RESULTS.md", "results.json", "steps.tsv")
UPLOAD_DIRS = ("logs", "go", "py", "ts")
LOCAL_ONLY = re.compile(r"\b[a-z][a-z0-9_]*_local_only\b")

# Fake values that tests feed in on purpose. Each entry: (file under the upload
# dir, a substring the line must contain to tie it to one test, the fake value).
KNOWN_TEST_FIXTURES = (
    # baseline-service: checks that an internal DB error (here containing a
    # fake DSN password) reaches the server log but never the HTTP response.
    ("go/apps/baseline-service.json", '"Test":"TestCreate_InternalErrorDoesNotLeak"', "password=hunter2"),
)


def password_values(repo: str, harness: str, out: str) -> list[tuple[str, str]]:
    found: set[str] = set()
    sources = [os.path.join(harness, f) for f in sorted(os.listdir(harness)) if f.endswith(".sh")]
    stack = os.path.join(repo, "tools", "local-dev-stack")
    for root, _dirs, files in os.walk(stack):
        sources += [os.path.join(root, f) for f in sorted(files)]
    for path in sources:
        with open(path, encoding="utf-8", errors="replace") as fh:
            found.update(LOCAL_ONLY.findall(fh.read()))
    values = [(f"T018_LOCAL_PASSWORD_{i:02d}", v) for i, v in enumerate(sorted(found), 1)]
    key_file = os.path.join(out, "work", "e2e", ".api-key")
    if os.path.isfile(key_file):
        with open(key_file, encoding="utf-8") as fh:
            key = fh.read().strip()
        if key:
            values.append(("T018_E2E_API_KEY", key))
    # Task 26: batch-e2e's two per-run API keys.
    bkeys = os.path.join(out, "work", "batch", ".api-keys")
    if os.path.isfile(bkeys):
        with open(bkeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_BATCH_API_KEY_{i + 1}", k))
    # Task 27: concept-e2e's two per-run API keys.
    ckeys = os.path.join(out, "work", "concept", ".api-keys")
    if os.path.isfile(ckeys):
        with open(ckeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_CONCEPT_API_KEY_{i + 1}", k))
    # Task 28: backfill-e2e's two per-run API keys.
    fkeys = os.path.join(out, "work", "backfill", ".api-keys")
    if os.path.isfile(fkeys):
        with open(fkeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_BACKFILL_API_KEY_{i + 1}", k))
    # Task 29: concept-alert-e2e's two per-run API keys.
    akeys = os.path.join(out, "work", "concept-alert", ".api-keys")
    if os.path.isfile(akeys):
        with open(akeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_CONCEPT_ALERT_API_KEY_{i + 1}", k))
    # Task 30: notify-e2e's channel-secret key (base64) and the two webhook signing secrets.
    nkeys = os.path.join(out, "work", "notify", ".keyring")
    if os.path.isfile(nkeys):
        with open(nkeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_NOTIFY_SECRET_{i + 1}", k))
    # Task 33: alerts-e2e's channel-secret key, webhook signing secret and bearer tokens.
    xkeys = os.path.join(out, "work", "alerts", ".keyring")
    if os.path.isfile(xkeys):
        with open(xkeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_ALERTS_SECRET_{i + 1}", k))
    # Task 41: the keys the demo generated on this machine; Task 45: those its test made on the Settings page.
    for name, label in ((".keys", "T018_DEMO_KEY"), (".made-keys", "T018_DEMO_MADE_KEY")):
        dkeys = os.path.join(out, "work", "demo", name)
        if os.path.isfile(dkeys):
            with open(dkeys, encoding="utf-8") as fh:
                for i, k in enumerate(x.strip() for x in fh if x.strip()):
                    values.append((f"{label}_{i + 1}", k))
    # Task 47: every password and key that the online version and its checks made.
    okeys = os.path.join(out, "work", "online", ".all-secrets")
    if os.path.isfile(okeys):
        with open(okeys, encoding="utf-8") as fh:
            for i, k in enumerate(x.strip() for x in fh if x.strip()):
                values.append((f"T018_ONLINE_SECRET_{i + 1}", k))
    # Task 25: the run's assertion key (kid:base64); the base64 part is the secret.
    akey_file = os.path.join(out, "work", ".assertion-key")
    if os.path.isfile(akey_file):
        with open(akey_file, encoding="utf-8") as fh:
            spec = fh.read().strip()
        if ":" in spec:
            values.append(("T018_ASSERTION_KEY", spec.split(":", 1)[1]))
    return values


def stage(out: str, upload: str) -> None:
    if os.path.exists(upload):
        shutil.rmtree(upload)
    os.makedirs(upload)
    for f in UPLOAD_FILES:
        if os.path.isfile(os.path.join(out, f)):
            shutil.copy2(os.path.join(out, f), os.path.join(upload, f))
    for d in UPLOAD_DIRS:
        if os.path.isdir(os.path.join(out, d)):
            shutil.copytree(os.path.join(out, d), os.path.join(upload, d), symlinks=True)


def excused(rel: str, line: bytes, suspicious: re.Pattern) -> bool:
    text = line.decode("utf-8", errors="replace")
    for path, marker, fake in KNOWN_TEST_FIXTURES:
        if rel == path and marker in text and fake in text:
            rest = text.replace(fake, "").encode()
            return not suspicious.search(rest)
    return False


def main() -> int:
    sys.dont_write_bytecode = True  # importing the package sanitizer must not leave __pycache__ in the package
    out, upload, repo = sys.argv[1], sys.argv[2], sys.argv[3]
    harness = os.path.dirname(os.path.abspath(__file__))
    sanitizer = os.path.join(harness, "..", "FDDP_Task20_Real_Infra_Run_Package", "runner", "sanitize.py")
    spec = importlib.util.spec_from_file_location("pkg_sanitize", sanitizer)
    pkg = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(pkg)

    values = password_values(repo, harness, out)
    stage(out, upload)
    env = dict(os.environ, **dict(values))
    res = subprocess.run(
        [sys.executable, "-I", sanitizer, upload] + [n for n, _ in values],
        env=env,
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        print(res.stdout + res.stderr, file=sys.stderr)
        return 1
    lines = res.stdout.splitlines()
    summary = lines[-1]
    n_local = sum(n.startswith("T018_LOCAL") for n, _ in values)
    has_key = "yes" if any(n == "T018_E2E_API_KEY" for n, _ in values) else "not found"
    sources = f"{n_local} dev placeholder passwords from the harness and the dev stack; e2e API key: {has_key}"
    report = [f"values checked: {len(values)} ({sources})"]
    report += lines[:-1]
    report.append(f"package sanitizer: {summary}")

    flagged = []
    for line in lines:
        m = re.match(r"review: (.+) has \d+ line\(s\)", line)
        if not m:
            continue
        rel = m.group(1).replace(os.sep, "/")
        with open(os.path.join(upload, rel), "rb") as fh:
            hits = [(i, l) for i, l in enumerate(fh.read().splitlines(), 1) if pkg.SUSPICIOUS.search(l)]
        left = [i for i, l in hits if not excused(rel, l, pkg.SUSPICIOUS)]
        for i, l in hits:
            if i not in left:
                report.append(f"known test fixture, not a credential: {rel} line {i}")
        if left:
            flagged.append(rel)
            report.append(f"flagged: {rel} lines {', '.join(map(str, left))}")
    head = summary.split(";")[0]
    deleted = re.search(r"(\d+) binary file\(s\) deleted", summary).group(1)
    report.append(f"{head}; {deleted} binary file(s) deleted; {len(flagged)} file(s) flagged for review")
    with open(os.path.join(upload, "sanitize-report.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(report) + "\n")
    print("\n".join(report))
    return 0


if __name__ == "__main__":
    sys.exit(main())
