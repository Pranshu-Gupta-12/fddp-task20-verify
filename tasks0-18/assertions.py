"""assertions.py: the harness side of Task 25 (tenant assertions, ADR-0015).

  assertions.py newkey <file>          write a fresh per-run key "kid:base64(32 bytes)" (mode 0600)
  assertions.py load <file>            load it into fddp, fddp_go_test and fddp_metrics (fddp_auth.put_key, as fddp_dev)
  assertions.py mint <tenant> <login>  print one assertion signed with $TEST_ASSERTION_KEY
  assertions.py check <repo> <file>    the db-assertions step: T2 for every cut-over login, every
                                       refusal case of fddp_auth.begin_tenant, the reader's view and
                                       chunks, the logins left on app.tenant_id, policy coverage and
                                       0026's fail-closed role checks

The assertion format is packages/auth-middleware's (tenant_assertion.go): v1.<kid>.<payload>.<mac>,
payload = base64url(JSON), mac = base64url(HMAC-SHA256(key, "v1.<kid>.<payload>")). The shared test
vector below is the one the Go signer is tested against, so the database verifier is held to the same
bytes. The key is never printed: psql runs with its statements on stdin and its error text is
reduced to the SQLSTATE. Passwords are the repository's *_local_only placeholders.
"""
import base64
import hashlib
import hmac
import json
import os
import secrets
import subprocess
import sys
import time
import uuid

VECTOR_KEY = "test-k1:AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="
VECTOR_TOKEN = ("v1.test-k1.eyJ0aWQiOiIxMTExMTExMS0yMjIyLTMzMzMtNDQ0NC01NTU1NTU1NTU1NTUiLCJzdWIiOiJ1c2VyLTEiLCJhdWQiOiJmZGRw"
                "X3F1ZXJ5IiwiaWF0IjoxNzAwMDAwMDAwLCJleHAiOjE3MDAwMDAwNjAsImp0aSI6IkFBRUNBd1FGQmdjSUNRb0xEQTBPRHcifQ."
                "IXHNPSLA-DXosyuvZSxrtj4CzKobT7zyN4RcFL-YkDI")
CUT_OVER = ["fddp_registry", "fddp_ingestion", "fddp_baseline", "fddp_query", "fddp_alert_rules", "fddp_notification"]
OLD_PATH = ["fddp_app"]
# Task 30 (0031, ADR-0020) and Task 31 (0032, ADR-0021): no table privilege, definer functions only.
NARROWED = ["fddp_notification_router", "fddp_stream", "fddp_dispatch", "fddp_alert_engine"]


def b64u(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def parse_key(spec: str) -> tuple[str, bytes]:
    kid, b64 = spec.split(",")[0].strip().split(":", 1)
    return kid, base64.b64decode(b64)


def sign(kid: str, key: bytes, claims: dict) -> str:
    signed = "v1." + kid + "." + b64u(json.dumps(claims, separators=(",", ":")).encode())
    return signed + "." + b64u(hmac.new(key, signed.encode(), hashlib.sha256).digest())


def mint(kid: str, key: bytes, tenant: str, login: str, iat_offset: int = 0, ttl: int = 60) -> str:
    now = int(time.time()) + iat_offset
    return sign(kid, key, {"tid": tenant, "sub": "harness", "aud": login, "iat": now, "exp": now + ttl,
                           "jti": b64u(secrets.token_bytes(16))})


# ---- psql ----

def psql(user: str, sql: str, port: int = 5432, db: str = "fddp", password: str | None = None) -> tuple[int, str, str]:
    """Runs sql (one session) from stdin; returns (rc, stdout, the SQLSTATEs of the errors)."""
    env = dict(os.environ, PGPASSWORD=password or ("fddp_dev_local_only" if user == "fddp_dev" else f"{user}_local_only"))
    p = subprocess.run(["psql", "-X", "-q", "-tA", "-v", "ON_ERROR_STOP=1", "-v", "VERBOSITY=verbose",
                        "-h", "localhost", "-p", str(port), "-U", user, "-d", db],
                       input=sql, capture_output=True, text=True, env=env)
    codes = [ln.split(":")[1].strip() for ln in p.stderr.splitlines() if ln.startswith("ERROR:") and ln.count(":") >= 2]
    return p.returncode, p.stdout.strip(), ",".join(codes)


def admin(sql: str, port: int = 5432, db: str = "fddp") -> str:
    rc, out, codes = psql("fddp_dev", sql, port, db)
    if rc != 0:
        raise SystemExit(f"admin SQL failed ({codes or 'no SQLSTATE'})")
    return out


FAILS: list[str] = []


def check(name: str, ok: bool) -> None:
    print(("OK   " if ok else "FAIL ") + name)
    if not ok:
        FAILS.append(name)


def begin(tok: str) -> str:
    return f"SELECT fddp_auth.begin_tenant('{tok}');\n"


# ---- commands ----

def cmd_newkey(path: str) -> None:
    kid = "ci" + secrets.token_hex(3)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as fh:
        fh.write(kid + ":" + base64.b64encode(secrets.token_bytes(32)).decode() + "\n")
    print(f"assertion key {kid} written")


def load_into(path: str, port: int, db: str) -> None:
    kid, key = parse_key(open(path, encoding="utf-8").read().strip())
    sql = (f"SELECT fddp_auth.put_key('{kid}', decode('{base64.b64encode(key).decode()}', 'base64'), "
           "now() - interval '1 hour', NULL);\n")
    rc, _, codes = psql("fddp_dev", sql, port, db)
    if rc != 0:
        raise SystemExit(f"loading the assertion key into {db} failed ({codes or 'no SQLSTATE'})")
    print(f"assertion key {kid} loaded into {db}")


def cmd_load(path: str) -> None:
    load_into(path, 5432, "fddp")
    load_into(path, 5432, "fddp_go_test")
    load_into(path, 5433, "fddp_metrics")


def cmd_mint(tenant: str, login: str) -> None:
    kid, key = parse_key(os.environ["TEST_ASSERTION_KEY"])
    print(mint(kid, key, tenant, login))


def cmd_check(repo: str, path: str) -> None:
    kid, key = parse_key(open(path, encoding="utf-8").read().strip())
    A, B = str(uuid.uuid4()), str(uuid.uuid4())
    m = lambda tenant, login, **kw: mint(kid, key, tenant, login, **kw)  # noqa: E731

    # Fixtures (as the owner): tenants A and B, each with a model, a version, a baseline and a
    # channel; drift metrics for both in TimescaleDB.
    ids = {}
    for t in (A, B):
        mdl, ver = str(uuid.uuid4()), str(uuid.uuid4())
        ids[t] = ver
        admin(f"""INSERT INTO tenants (id, name, tier, region) VALUES ('{t}', 't25-{t[:8]}', 'free', 'eu');
INSERT INTO models (id, tenant_id, name) VALUES ('{mdl}', '{t}', 'm');
INSERT INTO model_versions (id, model_id, tenant_id, version_label, feature_schema, status)
  VALUES ('{ver}', '{mdl}', '{t}', 'v1', '{{"x":"number"}}', 'active');
INSERT INTO baselines (model_version_id, tenant_id, type, reference_pointer) VALUES ('{ver}', '{t}', 'static', 's3://b/k');
INSERT INTO notification_channels (id, tenant_id, type, config, verified) VALUES (gen_random_uuid(), '{t}', 'email', '{{}}'::jsonb, true);
""")
        admin(f"INSERT INTO drift_metrics VALUES ('{t}', '{ver}', 'f', 'psi', now() - interval '1 hour', "
              f"now() - interval '55 minutes', 0.1, 1, 'stream');", 5433, "fddp_metrics")

    # 0. The shared test vector: the database verifies exactly the Go signer's bytes (the key is
    #    loaded for this check only, its "now" is the vector's).
    vk, vs = parse_key(VECTOR_KEY)
    check("test vector: Python signer = Go signer", sign(vk, vs, {
        "tid": "11111111-2222-3333-4444-555555555555", "sub": "user-1", "aud": "fddp_query",
        "iat": 1700000000, "exp": 1700000060, "jti": "AAECAwQFBgcICQoLDA0ODw"}) == VECTOR_TOKEN)

    table = {"fddp_registry": "models", "fddp_ingestion": "model_versions", "fddp_baseline": "baselines",
             "fddp_query": "model_versions", "fddp_alert_rules": "model_versions", "fddp_notification": "notification_channels"}

    # 1. T2 for each cut-over OLTP login: a self-set tenant opens nothing; a verified one opens
    #    only its own rows.
    for login in CUT_OVER:
        t = table[login]
        _, n_set, _ = psql(login, f"BEGIN; SET LOCAL app.tenant_id = '{A}'; SELECT count(*) FROM {t}; COMMIT;")
        _, n_cfg, _ = psql(login, f"BEGIN; SELECT set_config('app.tenant_id', '{A}', true) \\g /dev/null\n"
                                  f"SELECT count(*) FROM {t}; COMMIT;")
        _, n_ten, _ = psql(login, f"BEGIN; SET LOCAL app.tenant_id = '{A}'; SELECT count(*) FROM tenants; COMMIT;")
        check(f"T2 {login}: SET LOCAL / set_config of app.tenant_id gives no rows of {t} or tenants",
              n_set == "0" and n_cfg == "0" and n_ten == "0")
        rc, out, _ = psql(login, f"BEGIN;\n{begin(m(A, login))}SET LOCAL app.tenant_id = '{A}';\n"
                                 f"SELECT count(*) FROM {t} WHERE tenant_id = '{A}';\n"
                                 f"SELECT count(*) FROM tenants;\nCOMMIT;")
        lines = out.splitlines()
        check(f"{login}: with tenant A's assertion, A's rows of {t} and only A's tenant row",
              rc == 0 and len(lines) == 3 and lines[1] != "0" and lines[2] == "1")
        rc, out, _ = psql(login, f"BEGIN;\n{begin(m(A, login))}SET LOCAL app.tenant_id = '{B}';\n"
                                 f"SELECT count(*) FROM {t};\nCOMMIT;")
        check(f"{login}: A's assertion with app.tenant_id = B sees nothing", rc == 0 and out.splitlines()[-1] == "0")

    # Writes: the registry cannot write for a self-set tenant, can for the verified one.
    rc, _, codes = psql("fddp_registry", f"BEGIN; SET LOCAL app.tenant_id = '{A}';\n"
                                         f"INSERT INTO models (tenant_id, name) VALUES ('{A}', 'forged'); COMMIT;")
    check("T2 write: fddp_registry with a self-set tenant cannot insert (42501)", rc != 0 and "42501" in codes)
    rc, _, _ = psql("fddp_registry", f"BEGIN;\n{begin(m(A, 'fddp_registry'))}SET LOCAL app.tenant_id = '{A}';\n"
                                     f"INSERT INTO models (tenant_id, name) VALUES ('{A}', 'verified'); COMMIT;")
    check("fddp_registry with A's assertion inserts A's model", rc == 0)
    rc, _, codes = psql("fddp_registry", f"BEGIN;\n{begin(m(A, 'fddp_registry'))}SET LOCAL app.tenant_id = '{B}';\n"
                                         f"INSERT INTO models (tenant_id, name) VALUES ('{B}', 'cross'); COMMIT;")
    check("fddp_registry with A's assertion cannot insert for B (42501)", rc != 0 and "42501" in codes)

    # 2. Every refusal of begin_tenant: SQLSTATE 28000, nothing bound.
    L = "fddp_registry"
    good = m(A, L)
    parts = good.split(".")
    payload = json.loads(base64.urlsafe_b64decode(parts[2] + "=="))
    forged = dict(payload, tid=B)
    tampered = "v1." + parts[1] + "." + b64u(json.dumps(forged, separators=(",", ":")).encode()) + "." + parts[3]
    badmac = ".".join(parts[:3]) + "." + ("A" if parts[3][0] != "A" else "B") + parts[3][1:]
    other_key = sign("nokey", secrets.token_bytes(32), payload | {"jti": b64u(secrets.token_bytes(16))})
    cases = {
        "tampered payload": tampered, "tampered MAC": badmac, "wrong aud": m(A, "fddp_query"),
        "expired": m(A, L, iat_offset=-150), "future iat": m(A, L, iat_offset=60),
        "lifetime over 120 s": m(A, L, ttl=121), "unknown kid": other_key, "garbage": "v1.x.y.z",
        "empty": "", "not v1": "v2" + good[2:],
    }
    for name, tok in cases.items():
        rc, out, codes = psql(L, f"BEGIN;\n{begin(tok)}COMMIT;")
        check(f"refused: {name} (28000)", rc != 0 and codes.split(",")[0] == "28000")
    admin(f"SELECT fddp_auth.put_key('retired', decode('{base64.b64encode(secrets.token_bytes(32)).decode()}', 'base64'), "
          "now() - interval '2 hours', now() - interval '1 hour');")
    rc, _, codes = psql(L, f"BEGIN;\n{begin(sign('retired', secrets.token_bytes(32), payload))}COMMIT;")
    check("refused: retired kid (28000)", rc != 0 and codes.split(",")[0] == "28000")

    # Four uses, then refused.
    tok = m(A, L)
    results = [psql(L, f"BEGIN;\n{begin(tok)}COMMIT;")[0] for _ in range(5)]
    check("one assertion: 4 uses accepted, the 5th refused", results == [0, 0, 0, 0, results[4]] and results[4] != 0)

    # Tenant B's assertion while A is bound in the same transaction.
    rc, _, codes = psql(L, f"BEGIN;\n{begin(m(A, L))}{begin(m(B, L))}COMMIT;")
    check("refused: B's assertion in a transaction bound to A (28000)", rc != 0 and "28000" in codes)

    # The binding ends with the transaction and never reaches another connection.
    rc, out, _ = psql(L, f"BEGIN;\n{begin(m(A, L))}SELECT fddp_auth.current_tenant();\nCOMMIT;\n"
                         "SELECT coalesce(fddp_auth.current_tenant()::text, 'none');\n"
                         "BEGIN; SELECT coalesce(fddp_auth.current_tenant()::text, 'none'); COMMIT;")
    lines = out.splitlines()
    check("binding: this transaction only (none after COMMIT, none in the next transaction)",
          rc == 0 and len(lines) == 4 and lines[1] == A and lines[2] == "none" and lines[3] == "none")
    _, out, _ = psql(L, "SELECT coalesce(fddp_auth.current_tenant()::text, 'none');")
    check("binding: none on another connection", out == "none")

    # Read-only after begin_tenant (what BeginTx does for read-only transactions).
    rc, out, codes = psql("fddp_query", f"BEGIN;\n{begin(m(A, 'fddp_query'))}SET TRANSACTION READ ONLY;\n"
                                        f"SET LOCAL app.tenant_id = '{A}';\nSELECT count(*) FROM model_versions;\n"
                                        f"UPDATE model_versions SET status = status;\nCOMMIT;")
    check("begin_tenant, then SET TRANSACTION READ ONLY: reads work, a write is refused (25006)",
          "25006" in codes and out.splitlines()[1:2] == ["1"])

    # Runtime logins cannot touch the verifier's state.
    for sql, what in (("SELECT * FROM fddp_auth.keys", "read the keys"),
                      ("INSERT INTO fddp_auth.jti_uses VALUES ('x','x',gen_random_uuid(),now(),1)", "write jti_uses"),
                      ("INSERT INTO fddp_auth.bindings VALUES (pg_backend_pid(), pg_current_xact_id(), gen_random_uuid(), 'x')", "write bindings"),
                      ("SELECT fddp_auth.put_key('k', '\\x00'::bytea)", "call put_key")):
        bad = [lg for lg in CUT_OVER if psql(lg, sql + ";")[0] == 0]
        check(f"no cut-over login can {what}", not bad)

    # 3. TimescaleDB: the reader.
    R = "fddp_metrics_reader"
    tsq = lambda sql: psql(R, sql, 5433, "fddp_metrics")  # noqa: E731
    rc, _, codes = tsq("SELECT 1 FROM drift_metrics LIMIT 1;")
    check("reader: no SELECT on drift_metrics (42501)", rc != 0 and "42501" in codes)
    n_chunks = admin("SELECT count(*) FROM show_chunks('drift_metrics') c "
                     "WHERE has_table_privilege('fddp_metrics_reader', c, 'SELECT');", 5433, "fddp_metrics")
    check("reader: no chunk is readable", n_chunks == "0")
    chunk = admin("SELECT c::text FROM show_chunks('drift_metrics') c LIMIT 1;", 5433, "fddp_metrics")
    rc, _, codes = tsq(f"SELECT 1 FROM {chunk} LIMIT 1;")
    check("reader: direct chunk read refused (42501)", rc != 0 and "42501" in codes)
    _, n_stats, _ = tsq("SELECT count(*) FROM pg_stats WHERE tablename = 'drift_metrics' OR tablename LIKE '\\_hyper\\_%';")
    check("reader: no table or chunk statistics visible", n_stats == "0")
    _, n_none, _ = tsq("SELECT count(*) FROM drift_metrics_reader_v;")
    _, n_set, _ = tsq(f"BEGIN; SET LOCAL app.tenant_id = '{A}'; SELECT count(*) FROM drift_metrics_reader_v; COMMIT;")
    check("T2 reader: the view shows nothing without, or with a self-set, tenant", n_none == "0" and n_set == "0")
    rc, out, _ = tsq(f"BEGIN;\n{begin(m(A, R))}SELECT count(*), count(*) FILTER (WHERE tenant_id = '{A}') "
                     f"FROM drift_metrics_reader_v;\nCOMMIT;")
    check("reader: with A's assertion the view shows A's rows only", rc == 0 and out.splitlines()[-1] == "1|1")
    # Refused; on TimescaleDB the refusal of a write through the view may come from the planner
    # rather than as 42501 (run #26), so any error counts, and the row must be unchanged.
    rc, _, codes = tsq(f"BEGIN;\n{begin(m(A, R))}UPDATE drift_metrics_reader_v SET value = 0;\nCOMMIT;")
    val = admin(f"SELECT value FROM drift_metrics WHERE tenant_id = '{A}';", 5433, "fddp_metrics")
    check(f"reader: no write through the view (refused: {codes or 'no SQLSTATE'}; value unchanged)", rc != 0 and val == "0.1")
    _, w, _ = psql("fddp_metrics_app", "SELECT has_function_privilege('fddp_auth.begin_tenant(text)', 'EXECUTE');",
                   5433, "fddp_metrics")
    check("metrics writer (not cut over) has no part in the verifier", w in ("f", ""))

    # 4. Logins left on app.tenant_id (owner decisions A2, A3) still work.
    #    Task 31 (0032): fddp_app (test only) is the last one.
    for login, t in (("fddp_app", "models"),):
        _, n, _ = psql(login, f"BEGIN; SET LOCAL app.tenant_id = '{A}'; SELECT count(*) FROM {t}; COMMIT;")
        check(f"{login} (not cut over): app.tenant_id still opens {t}", n not in ("", "0"))
    # Task 30 (0031) and Task 31 (0032): the narrowed worker logins read no table, whatever app.tenant_id they set.
    for login, t, mig in (("fddp_notification_router", "notification_channels", "0031"), ("fddp_stream", "baselines", "0031"),
                          ("fddp_dispatch", "notification_channels", "0031"), ("fddp_alert_engine", "model_versions", "0032")):
        rc, n, codes = psql(login, f"BEGIN; SET LOCAL app.tenant_id = '{A}'; SELECT count(*) FROM {t}; COMMIT;")
        check(f"{login} (narrowed, {mig}): app.tenant_id opens nothing in {t} (refused: {codes or 'no SQLSTATE'})", rc != 0 and n == "")

    # 5. Coverage: every RLS table with a tenant column that a cut-over login can reach has the
    #    restrictive policy for all six.
    missing = admin(f"""SELECT coalesce(string_agg(DISTINCT c.relname, ' '), '') FROM pg_class c
  JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = CASE WHEN c.relname = 'tenants' THEN 'id' ELSE 'tenant_id' END
                     AND a.atttypid = 'uuid'::regtype AND NOT a.attisdropped
 WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r'
   AND EXISTS (SELECT 1 FROM unnest(ARRAY{CUT_OVER}::text[]) r, unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE']) p
                WHERE has_table_privilege(r, c.oid, p))
   AND NOT EXISTS (SELECT 1 FROM pg_policies pp WHERE pp.tablename = c.relname AND pp.policyname = 'tenant_assertion'
                     AND pp.permissive = 'RESTRICTIVE' AND pp.roles @> ARRAY{CUT_OVER}::name[]);""")
    check(f"coverage: every reachable tenant table has the restrictive policy (missing: {missing or 'none'})", missing == "")

    # 6. 0026 fail-closed: an unsafe existing router login or a login owner stops it before any change.
    for prep, undo, msg in (("ALTER ROLE fddp_notification_router CREATEDB", "ALTER ROLE fddp_notification_router NOCREATEDB",
                             "fddp_notification_router exists with an unsafe attribute"),
                            ("ALTER ROLE fddp_auth_owner LOGIN", "ALTER ROLE fddp_auth_owner NOLOGIN",
                             "fddp_auth_owner exists with LOGIN")):
        db = "t25_failclosed_" + secrets.token_hex(3)
        admin(f"CREATE DATABASE {db};")
        try:
            files = sorted(f for f in os.listdir(os.path.join(repo, "packages/db-schema/migrations")) if f.endswith(".sql"))
            for f in files:
                if f.startswith("0026_"):
                    break
                sql = open(os.path.join(repo, "packages/db-schema/migrations", f), encoding="utf-8").read()
                if psql("fddp_dev", sql, 5432, db)[0] != 0:
                    raise SystemExit(f"scratch migration {f} failed")
            before = admin("SELECT count(*) FROM pg_policy;", 5432, db)
            admin(prep + ";")
            sql = open(os.path.join(repo, "packages/db-schema/migrations/0026_tenant_assertions.sql"), encoding="utf-8").read()
            env = dict(os.environ, PGPASSWORD="fddp_dev_local_only")
            p = subprocess.run(["psql", "-X", "-q", "-v", "ON_ERROR_STOP=1", "-h", "localhost", "-U", "fddp_dev", "-d", db],
                               input=sql, capture_output=True, text=True, env=env)
            after = admin("SELECT count(*) FROM pg_policy;", 5432, db)
            schema = admin("SELECT count(*) FROM pg_namespace WHERE nspname = 'fddp_auth';", 5432, db)
            check(f"0026 fail-closed: '{msg}' stops it, nothing changed",
                  p.returncode != 0 and msg in p.stderr and before == after and schema == "0")
        finally:
            admin(undo + ";")
            admin(f"DROP DATABASE IF EXISTS {db} WITH (FORCE);")

    admin(f"DELETE FROM notification_channels WHERE tenant_id IN ('{A}','{B}'); DELETE FROM baselines WHERE tenant_id IN ('{A}','{B}');"
          f"DELETE FROM model_versions WHERE tenant_id IN ('{A}','{B}'); DELETE FROM models WHERE tenant_id IN ('{A}','{B}');"
          f"DELETE FROM tenants WHERE id IN ('{A}','{B}');")
    admin(f"DELETE FROM drift_metrics WHERE tenant_id IN ('{A}','{B}');", 5433, "fddp_metrics")
    print(f"db-assertions: {len(FAILS)} failed")
    if FAILS:
        raise SystemExit(1)


if __name__ == "__main__":
    a = sys.argv[1:]
    if a[:1] == ["newkey"] and len(a) == 2:
        cmd_newkey(a[1])
    elif a[:1] == ["load"] and len(a) == 2:
        cmd_load(a[1])
    elif a[:1] == ["mint"] and len(a) == 3:
        cmd_mint(a[1], a[2])
    elif a[:1] == ["check"] and len(a) == 3:
        cmd_check(a[1], a[2])
    else:
        raise SystemExit(__doc__)
