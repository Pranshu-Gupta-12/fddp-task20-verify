"""load_e2e.py <step> (Task 42): the load test against the running demo.

Only load-e2e.sh calls it, step by step, on the same machine as the demo. The
load itself comes from the repository's own program (tools/load-test, built to
$LOAD_TEST). Speeds are measured, not judged: machines differ. What must hold on
any machine makes a step fail. Standard library only.
"""
import collections
import json
import math
import os
import random
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))  # python3 -I leaves it out
import demo_e2e as d

WINDOW = 300  # seconds: the drift worker's window
LIMIT = 400   # predictions a second per workspace: the gateway's default
ACCEPTED = "202"

# Runs in the repair worker's container, which can read the stored predictions.
STORED = """
import os, sys
from batch_worker.archive import ArchiveReader, s3_filesystem
e = os.environ
bucket = e["ARCHIVE_BUCKET"]
r = ArchiveReader(s3_filesystem(e["ARCHIVE_S3_ENDPOINT"], "us-east-1", e["ARCHIVE_S3_ACCESS_KEY_ID"], e["ARCHIVE_S3_SECRET_ACCESS_KEY"]), bucket)
seen = set()
for tenant in sys.argv[1:]:
    for x in r.read(tenant, r._files(f"{bucket}/tenant_id={tenant}"), ["tenant_id", "event_id", "model_version_id", "occurred_at", "kafka_partition", "kafka_offset"]):
        at = x["kafka_partition"], x["kafka_offset"]
        if at not in seen:  # a file may be written twice; the queue's position tells
            seen.add(at)
            print(x["event_id"], x["model_version_id"], x["occurred_at_ns"] // 300_000_000_000)
"""


def stored():
    """Every stored prediction of the load test's workspaces: (ID, version, window number)."""
    tenants = sorted({t["tenant"] for t in d.remember("load")})
    r = subprocess.run(["docker", "exec", "fddp-demo-repair-worker-1", "python", "-c", STORED, *tenants], capture_output=True, text=True, timeout=300)
    if r.returncode:
        print("the stored predictions could not be read:", r.stderr[-300:])
        return []
    return [(i, v, int(n)) for i, v, n in (line.split() for line in r.stdout.splitlines())]


def start(name, which, *args):
    """Starts the load test program for some targets; its log is <name>.tsv."""
    path = os.path.join(d.WORK, f"{name}-targets.json")
    with open(path, "w", encoding="utf-8") as f:
        json.dump([{k: t[k] for k in ("key", "model_id", "model_version_id", "rows")} for t in which], f)
    return subprocess.Popen([os.environ["LOAD_TEST"], args[0], "-site", d.SITE, "-targets", path, "-log", os.path.join(d.WORK, name + ".tsv"), *args[1:]],
                            stdout=subprocess.PIPE, text=True)


def finish(p, limit):
    out, _ = p.communicate(timeout=limit)
    if p.returncode:
        d.fail(f"the load test program ended with {p.returncode}")
    return json.loads(out)


def log(name):
    """(when it was due in seconds, status, event ID) of every prediction."""
    with open(os.path.join(d.WORK, name + ".tsv"), encoding="utf-8") as f:
        return [(int(due) / 1000, status, event) for due, status, _, event in (line.rstrip("\n").split("\t") for line in f)]


def accepted(name):
    return {event for _, status, event in log(name) if status == ACCEPTED}


def all_stored(name, seconds):
    """Waits until every accepted prediction is stored; how long that took."""
    want, begin = accepted(name), time.monotonic()
    if not want:
        d.fail("nothing was accepted")

    def complete():
        missing = len(want - {event for event, _, _ in stored()})
        if missing:
            print(f"{missing} of {len(want)} not stored yet", flush=True)
        return not missing

    d.until(seconds, f"all {len(want)} accepted predictions are stored", complete)
    return time.monotonic() - begin


def drift_counts(rows, windows=None):
    """Per version and window: predictions counted in the drift results, and stored."""
    kept = collections.Counter((v, n) for _, v, n in rows)
    out, browsers = {}, {}
    for t in d.remember("load"):
        if t["who"] not in browsers:
            browsers[t["who"]] = d.Browser()
            d.sign_in(browsers[t["who"]], t["who"], t["password"])
        got = {int(d.at(p["window_start"]).timestamp()) // WINDOW: p["sample_count"]
               for p in d.points(browsers[t["who"]], {"id": t["model_id"]}, {"id": t["model_version_id"]}, "amount")}
        for (v, n), count in kept.items():
            if v == t["model_version_id"] and (n in windows if windows else n >= t["first_window"]):
                out[v, n] = got.get(n, 0), count
    return out


def ready(baseline):
    if baseline["stats_status"] == "failed":
        d.fail(f"the baseline: {baseline.get('stats_error')}")
    return baseline["stats_status"] == "ready"


def well(h):
    """The Health page's answer: every program runs, and nothing is wrong."""
    return h["programs"] and all(p["running"] for p in h["programs"]) and not h["warnings"]


# ---- the steps ----

def prepare():
    """Two companies with two models each; every model has a key, normal data and a baseline."""
    random.seed(42)
    targets = []
    for company in ("busy", "quiet"):
        b, who = d.Browser(), f"{company}-{os.urandom(4).hex()}@example.test"
        password = d.register(b, who)
        tenant = d.sign_in(b, who, password)["tenant_id"]
        for n in (1, 2):
            m = b.api("/v1/models", "POST", 201, {"name": f"load-{company}-{n}"})
            v = b.api(f"/v1/models/{m['id']}/versions", "POST", 201, {
                "version_label": "v1", "feature_schema": {"amount": "number", "shop": "string", "online": "boolean"}, "prediction_schema": {"is_fraud": "boolean"}})
            key = b.api("/v1/api-keys", "POST", 201, {"scopes": ["ingest"]})["key"]
            with open(os.path.join(d.WORK, ".made-keys"), "a", encoding="utf-8") as f:
                f.write(key + "\n")
            rows = [{"features": {"amount": round(random.lognormvariate(3.6, 0.8), 2), "shop": random.choice(["books", "toys", "travel"]), "online": random.random() < 0.5},
                     "prediction": {"is_fraud": random.random() < 0.1}} for _ in range(200)]
            targets.append({"company": company, "who": who, "password": password, "tenant": tenant, "key": key,
                            "model_id": m["id"], "model_version_id": v["id"], "rows": rows})
    d.remember("load", targets)
    r = finish(start("normal", targets, "steady", "-rate", "100", "-for", "20s"), 120)
    if r["accepted"] != r["sent"]:
        d.fail(f"normal data: {r}")
    all_stored("normal", 240)
    days = {v: n * WINDOW for _, v, n in stored()}
    for t in targets:
        b = d.Browser()
        d.sign_in(b, t["who"], t["password"])
        path = f"/v1/models/{t['model_id']}/versions/{t['model_version_id']}/baselines"
        day = time.strftime("%Y-%m-%d", time.gmtime(days[t["model_version_id"]]))
        made = b.api(path, "POST", 201, {"type": "static", "reference_pointer": f"s3://fddp-raw-predictions/tenant_id={t['tenant']}/date={day}/"})
        d.until(180, "the baseline", lambda b=b, one=f"{path}/{made['id']}": ready(b.api(one)))
        t["first_window"] = int(time.time()) // WINDOW  # this one closes with a baseline
    d.remember("load", targets)
    print("two companies, four models, each with a key and a baseline")


def speed():
    """Faster and faster, with the gateway's limits raised, until the platform does not keep up."""
    r = finish(start("speed", d.remember("load"), "speed"), 900)
    r["stored_after"] = all_stored("speed", 900)
    r["accepted"] = sum(s["accepted"] for s in r["steps"])
    r["tried"] = r["steps"][-1]["rate"]  # when even this one did not break, faster ones are unknown
    d.remember("load-speed", r)
    for s in r["steps"]:
        print(f"{s['rate']:.0f} a second: {s['accepted']} of {s['sent']} accepted, 99 of 100 within {s['p99_ms']} ms")
    print(f"99 of 100 within {r['goal_ms']} ms up to {r['within_goal']:.0f} a second; it kept up at {r['top']:.0f} (fastest tried: {r['tried']:.0f}); all {r['accepted']} accepted ones were stored {r['stored_after']:.0f} seconds later")
    if r["top"] < LIMIT:
        d.fail(f"the platform does not take the {LIMIT} a second that one workspace may send")


def neighbour():
    """The gateway's normal limits again: one company sends far too much, the other must not notice."""
    d.until(120, "the gateway is back", lambda: d.Browser().once("GET", d.SITE + "/auth/session").status == 401)
    busy, quiet = ([t for t in d.remember("load") if t["company"] == c] for c in ("busy", "quiet"))
    calm = "steady", "-rate", "20", "-for", "40s"
    alone = finish(start("alone", quiet, *calm), 120)
    crowd = start("busy", busy, "steady", "-rate", str(4 * LIMIT), "-for", "44s")
    time.sleep(2)
    beside = finish(start("beside", quiet, *calm), 120)
    crowd = finish(crowd, 120)
    d.remember("load-neighbour", {"alone": alone, "beside": beside, "busy": crowd})
    print(f"alone: {alone}\nbeside the busy one: {beside}\nthe busy one: {crowd}")
    if alone["accepted"] != alone["sent"] or beside["accepted"] != beside["sent"]:
        d.fail("the quiet company lost predictions")
    fair = LIMIT * 44 + 2 * LIMIT  # its limit, and the burst it may start with
    if crowd["failed"] or not 0.7 * fair <= crowd["accepted"] <= 1.05 * fair:
        d.fail(f"the busy company got {crowd['accepted']} in, {crowd['failed']} failed; its limit allows about {fair}")


def breakdown():
    """A stopped drift worker and a stopped queue during the load: nothing accepted may be lost."""
    targets = d.remember("load")
    end = math.ceil((time.time() + 75) / WINDOW) * WINDOW  # a window ends while the drift worker is away

    def sleep_to(t):
        time.sleep(max(t - time.time(), 0))

    sleep_to(end - 60)
    load = start("breakdown", targets, "steady", "-rate", "120", "-for", "300s")
    away = {}
    for part, stop, back in (("stream-worker", end - 20, end + 40), ("kafka", end + 90, end + 120)):
        sleep_to(stop)
        t = time.time()
        d.compose("stop", part)
        sleep_to(back)
        d.compose("start", part)
        away[part] = round(time.time() - t)
        print(f"{part} was away for {away[part]} seconds", flush=True)
    r = finish(load, 400)
    rows = log("breakdown")
    lost = [due for due, status, _ in rows if status != ACCEPTED]
    r["away"], r["no_intake"] = away, round(max(lost) - min(lost)) if lost else 0
    print(r)
    if [due for due in lost if due < end + 80]:
        d.fail("predictions were not accepted while only the drift worker was away")
    if [due for due in lost if due > end + 180]:
        d.fail("a minute after the queue came back, predictions are still not accepted")
    r["stored_after"] = round(all_stored("breakdown", 400))
    windows = end // WINDOW - 1, end // WINDOW
    kept = stored()

    def counted():
        both = drift_counts(kept, windows)
        wrong = {k: x for k, x in both.items() if x[0] != x[1]}
        if wrong or len(both) != 2 * len(targets):
            print(f"drift counts still differ from what is stored: {sorted(wrong.values())}", flush=True)
            return None
        return both

    sleep_to(end + WINDOW + 45)
    r["counted"] = sum(x[0] for x in d.until(240, "every stored prediction is counted in the drift results", counted).values())
    d.remember("load-breakdown", r)
    print(f"all {r['accepted']} accepted predictions are stored, and every one in the drift results")


def recovered():
    """The Health page shows a platform that is well again."""
    b, _ = d.demo_user()
    d.until(600, "everything is working", lambda: well(b.api("/auth/operator/health")))
    print("all programs run, no warning is left")


def results():
    """The page for tools/load-test/README.md."""
    s, n, x = d.remember("load-speed"), d.remember("load-neighbour"), d.remember("load-breakdown")
    both = drift_counts(stored())
    counted, kept = (sum(v[i] for v in both.values()) for i in (0, 1))
    with open("/proc/meminfo", encoding="utf-8") as f:
        memory = next(line for line in f if line.startswith("MemTotal")).split()[1]
    print(f"""Measured on {time.strftime('%d %B %Y')}, on one GitHub machine with {os.cpu_count()} processors and {int(memory) / 1048576:.0f} GB of memory,
which ran the whole demo and the load test together.

| Question | Answer |
|---|---|
| Up to which speed are 99 of 100 predictions accepted within {s['goal_ms']:.0f} ms? | {s['within_goal']:.0f} a second |
| At which speed did it still keep up? | {s['top']:.0f} a second{', the fastest one tried' if s['top'] == s['tried'] else ''} |
| How long until all {s['accepted']} predictions of this test were stored? | {s['stored_after']:.0f} seconds |
| One company sends {n['busy']['rate']:.0f} a second, with a limit of {LIMIT}. What gets in? | {n['busy']['accepted'] / 44:.0f} a second |
| What does another company notice? 99 of 100 within | {n['alone']['p99_ms']} ms before, {n['beside']['p99_ms']} ms then; nothing refused |
| The drift worker stops for {x['away']['stream-worker']} seconds. What is lost? | Nothing |
| The queue stops for {x['away']['kafka']} seconds. What is lost? | Nothing that was accepted; for {x['no_intake']} seconds new predictions got an error |
| Predictions counted in the drift results, of all that were stored | {counted} of {kept} |

| Predictions a second | Accepted | Half within | 99 of 100 within |
|---|---|---|---|""")
    for r in s["steps"]:
        print(f"| {r['rate']:.0f} | {r['accepted']} of {r['sent']} | {r['p50_ms']} ms | {r['p99_ms']} ms |")


if __name__ == "__main__":
    {f.__name__: f for f in (prepare, speed, neighbour, breakdown, recovered, results)}[sys.argv[1]]()
