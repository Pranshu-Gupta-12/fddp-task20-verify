"""sanitize.py OUT_DIR NAME [NAME...]

Runs inside the runner container after the kits finish, before anything is
copied to the host. For every environment variable NAME given, every
occurrence of its value in every file under OUT_DIR is replaced by
"[REDACTED:NAME]". The values themselves are never printed. Binary files
that contain a value are deleted. Passwords embedded in postgres:// URLs
are masked as well. The last output line is a one-line summary.
"""

import os
import re
import sys

URL_PW = re.compile(rb"(postgres(?:ql)?://[^:/@\s]+:)[^@\s]+@")
SUSPICIOUS = re.compile(rb"(?i)(password=\S|_local_only|secret_access_key=\S)")


def main() -> int:
    out_dir, names = sys.argv[1], sys.argv[2:]
    secrets = []
    for name in names:
        value = os.environ.get(name, "")
        if len(value) >= 8:
            secrets.append((name, value.encode()))
    replaced = {name: 0 for name, _ in secrets}
    files_changed, deleted, url_masked = 0, [], 0
    suspicious = []
    for root, _dirs, files in os.walk(out_dir):
        for fn in files:
            path = os.path.join(root, fn)
            if os.path.islink(path) or not os.path.isfile(path):
                continue
            with open(path, "rb") as fh:
                data = fh.read()
            rel = os.path.relpath(path, out_dir)
            if b"\x00" in data[:8192]:
                if any(v in data for _, v in secrets):
                    os.remove(path)
                    deleted.append(rel)
                continue
            new = data
            for name, value in secrets:
                n = new.count(value)
                if n:
                    replaced[name] += n
                    new = new.replace(value, b"[REDACTED:" + name.encode() + b"]")
            new, k = URL_PW.subn(rb"\1***@", new)
            url_masked += k
            if new != data:
                files_changed += 1
                with open(path, "wb") as fh:
                    fh.write(new)
            hits = sum(1 for line in new.splitlines() if SUSPICIOUS.search(line))
            if hits:
                suspicious.append((rel, hits))
    for name in replaced:
        print(f"{name}: {replaced[name]} occurrence(s) replaced")
    print(f"postgres:// URL passwords masked: {url_masked}")
    for rel in deleted:
        print(f"deleted binary file containing a password value: {rel}")
    for rel, hits in suspicious:
        print(f"review: {rel} has {hits} line(s) with a credential-like pattern (no known value)")
    total = sum(replaced.values())
    print(
        f"redacted {total} password occurrence(s) in {files_changed} file(s); "
        f"{len(deleted)} binary file(s) deleted; {len(suspicious)} file(s) flagged for review"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
