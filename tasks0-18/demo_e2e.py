"""demo_e2e.py <check> (Task 41): uses the running demo as a visitor's browser would.

Only demo-e2e.sh calls it, against docker-compose.demo.yml on this machine. No
browser is involved: pages are fetched and their forms filled in over HTTP,
cookies kept by hand (some are Secure, which a browser accepts for localhost).
Standard library only. Exit 0 when the check holds.
"""
import html
import http.client
import json
import os
import re
import subprocess
import sys
import time
import urllib.parse
from datetime import datetime, timedelta, timezone

SITE = "http://localhost:8000"
MAIL = "http://localhost:8025"
KEYCLOAK = "http://keycloak.localhost:8180"
USER, PASSWORD = "demo@fddp.localhost", "fddp_demo_local_only"  # as printed by the demo
MODEL = "sample-card-fraud"
REPAIRS = {MODEL: "is_fraud", "sample-late-payment": "pays_late", "sample-support-topic": "topic", "sample-house-price": "price"}  # Task 43
WORK = os.environ["DEMO_WORK"]


def fail(msg):
    sys.exit("FAIL: " + msg)


class Reply:
    def __init__(self, url, status, headers, body):
        self.url, self.status, self.headers, self.body, self.raw = url, status, headers, body.decode("utf-8", "replace"), body

    def json(self):
        return json.loads(self.body)

    def brief(self):
        title = re.search(r"(?s)<title>(.*?)</title>", self.body)
        return f"{self.status} at {self.url.split('?')[0]}" + (f" ({title.group(1).strip()})" if title else "")


class Browser:
    """One visitor: cookies per site, redirects followed one by one."""

    def __init__(self):
        self.jar = {}

    def once(self, method, url, form=None, body=None, headers=None):
        u = urllib.parse.urlsplit(url)
        if u.hostname != "localhost" and not u.hostname.endswith(".localhost"):
            fail(f"the demo leads to another computer: {u.hostname}")
        h = dict(headers or {}, Host=u.netloc)
        cookies = self.jar.setdefault(u.netloc, {})
        if cookies:
            h["Cookie"] = "; ".join(f"{k}={v}" for k, v in cookies.items())
        if form is not None:
            body, h["Content-Type"] = urllib.parse.urlencode(form), "application/x-www-form-urlencoded"
        c = http.client.HTTPConnection("127.0.0.1", u.port or 80, timeout=30)
        try:
            c.request(method, (u.path or "/") + ("?" + u.query if u.query else ""), body=body, headers=h)
            r = c.getresponse()
            for line in r.headers.get_all("Set-Cookie") or []:
                pair, *attrs = [x.strip() for x in line.split(";")]
                name, _, value = pair.partition("=")
                if "max-age=0" in [a.lower() for a in attrs] or not value:
                    cookies.pop(name, None)
                else:
                    cookies[name] = value
            return Reply(url, r.status, r.headers, r.read())
        finally:
            c.close()

    def go(self, url, form=None):
        r = self.once("POST" if form is not None else "GET", url, form=form)
        for _ in range(15):
            if r.status not in (301, 302, 303, 307):
                return r
            r = self.once("GET", urllib.parse.urljoin(r.url, r.headers["Location"]))
        fail("too many redirects")

    def api(self, path, method="GET", want=200, body=None):
        h = {"Origin": SITE}
        if body is not None:
            h["Content-Type"] = "application/json"
        r = self.once(method, SITE + path, body=json.dumps(body) if body is not None else None, headers=h)
        if r.status != want:
            fail(f"{method} {path.split('?')[0]}: {r.status}, want {want}: {r.body[:200]}")
        return r.json() if r.body else None


def form_action(page, kind):
    m = re.search(r'(?s)<form[^>]*\baction="([^"]*login-actions/' + kind + r'[^"]*)"', page.body)
    return html.unescape(m.group(1)) if m else None


def sign_in(b, user, password):
    page = b.go(SITE + "/auth/login")
    action = form_action(page, "authenticate")
    if action:
        if not page.url.startswith(KEYCLOAK + "/"):
            fail(f"the sign-in form is at {page.url.split('?')[0]}")
        page = b.go(action, {"username": user, "password": password, "credentialId": ""})
    if page.url != SITE + "/" or page.status != 200:
        fail(f"signing in ended with {page.brief()}")
    s = b.once("GET", SITE + "/auth/session")
    if s.status != 200:
        fail(f"no session after signing in: {s.status}")
    return s.json()


def demo_user():
    b = Browser()
    return b, sign_in(b, USER, PASSWORD)


def sample(b, name=MODEL, labels=("v1",)):
    m = [x for x in b.api("/v1/models") if x["name"] == name]
    if len(m) != 1:
        fail(f"{len(m)} models named {name}")
    v = b.api(f"/v1/models/{m[0]['id']}/versions")
    v = v["versions"] if isinstance(v, dict) else v
    v = sorted(v, key=lambda x: x["version_label"])
    if [x["version_label"] for x in v] != list(labels):
        fail(f"versions of {name}: {[x['version_label'] for x in v]}")
    return m[0], v[0]


def series(b, m, v, **query):
    s = b.api(f"/v1/models/{m['id']}/versions/{v['id']}/drift?" + urllib.parse.urlencode(query))
    return s


def points(b, m, v, feature, metric="psi", window="24h"):
    s = series(b, m, v, window=window, feature_name=feature, metric_type=metric)
    if len(s) != 1 or s[0]["computed_by"] != "stream":
        fail(f"{feature} {metric}: {[(x['metric_type'], x['computed_by']) for x in s]}")
    return sorted(s[0]["points"], key=lambda p: p["window_start"])


def at(ts):
    return datetime.fromisoformat(ts)


def until(seconds, what, f):
    end = time.monotonic() + seconds
    while True:
        r = f()
        if r:
            return r
        if time.monotonic() > end:
            fail(f"{what}: not within {seconds} seconds")
        time.sleep(3)


def mails(to):
    r = Browser().once("GET", f"{MAIL}/api/v1/search?" + urllib.parse.urlencode({"query": f'to:"{to}"'}))
    if r.status != 200:
        fail(f"the mailbox answered {r.status}")
    return r.json()["messages"]


def alert_mail(to, model, version, *lines):
    """The e-mail with these lines, of an alert on amount, names the model and holds no internal number (Task 47, ADR-0041, O11)."""
    def found():
        for x in mails(to):
            if x["Subject"] in ("Feature Drift: Warning alert", "Feature Drift: Critical alert") and x["From"]["Name"] == "Feature Drift":
                text = Browser().once("GET", f"{MAIL}/api/v1/message/{x['ID']}").json()["Text"].replace("\r\n", "\n")
                if all(f"\n{line}\n" in text for line in lines):
                    return text
        return None
    text = until(180, f"the alert's e-mail to {to} with {lines}", found)
    if not text.startswith(f'{model}, version {version}: the input "amount" has changed.\n') or not text.strip().endswith(f"See it under Alerts: {SITE}"):
        fail(f"the alert's e-mail: {text}")
    if re.search(r"[0-9a-f]{8}-[0-9a-f]{4}-", text):
        fail(f"the alert's e-mail holds an internal number: {text}")


def remember(name, value=None):
    """Keep a value from before the demo was stopped, to compare with after."""
    path = os.path.join(WORK, name + ".json")
    if value is None:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(value, f)


# ---- the checks ----

def signin():
    b, s = demo_user()
    if s.get("role") != "owner":
        fail(f"the demo user's role is {s.get('role')!r}")
    page = b.once("GET", SITE + "/")
    if 'id="root"' not in page.body:
        fail("the first page is not the dashboard")
    wrong = Browser()
    p = wrong.go(form_action(wrong.go(SITE + "/auth/login"), "authenticate"), {"username": USER, "password": "not-it", "credentialId": ""})
    if p.url.startswith(SITE) or wrong.once("GET", SITE + "/auth/session").status == 200:
        fail("a wrong password signs in")
    print("the demo user signs in at", KEYCLOAK, "and owns the sample workspace; a wrong password does not")


def model():
    b, _ = demo_user()
    m, v = sample(b)
    if "invented" not in (m.get("description") or ""):
        fail("the sample model does not say that its data is invented")
    base = b.api(f"/v1/models/{m['id']}/versions/{v['id']}/baselines")["baselines"]
    if [x["stats_status"] for x in base] != ["ready"]:
        fail(f"baselines: {[(x['type'], x['stats_status']) for x in base]}")
    print("one sample model, labelled as invented, with one ready baseline")


def drift():
    b, _ = demo_user()
    m, v = sample(b)
    p = points(b, m, v, "amount")
    history = p[:1]  # the first day: full windows without a gap (live predictions follow after one)
    for x in p[1:]:
        if x["sample_count"] != 200 or at(x["window_start"]) - at(history[-1]["window_start"]) != timedelta(minutes=5):
            break
        history.append(x)
    if len(history) < 270:
        fail(f"{len(p)} points, the first {len(history)} full and without a gap")
    before, after = [x["value"] for x in history[:190]], [x["value"] for x in history[-40:]]
    if max(before) >= 0.2 or min(after) <= 0.2:
        fail(f"amount: at most {max(before):.3f} before the change, at least {min(after):.3f} after it")
    steady = [x["value"] for x in points(b, m, v, "account_age_days")]
    if sum(steady) / len(steady) >= 0.1:
        fail("the feature that never changes drifts")
    remember("drift", {"points": len(history), "last": history[-1]})
    print(f"amount: {len(history)} points, at most {max(before):.3f} before and at least {min(after):.3f} after the change")


def live():
    b, _ = demo_user()
    m, v = sample(b)
    newest = points(b, m, v, "amount")[-1]["window_end"]
    p = until(900, "a new point on the chart",
              lambda: next((x for x in points(b, m, v, "amount") if x["window_end"] > newest), None))
    if p["sample_count"] < 20 or p["value"] <= 0.2:
        fail(f"the new point: {p}")
    print(f"live predictions reach the chart: a new point with {p['sample_count']} predictions, value {p['value']:.3f}")


def alert():
    b, _ = demo_user()
    m, v = sample(b)
    got = b.api(f"/v1/alerts?model_id={m['id']}")["alerts"]
    if len(got) != 1 or got[0]["feature_name"] != "amount" or got[0]["status"] == "resolved":
        fail(f"alerts: {[(x['feature_name'], x['status']) for x in got]}")
    alert_mail(USER, m["name"], v["version_label"], "Measure: PSI")
    remember("alert", got[0]["id"])
    print("one open alert on amount, and its e-mail is in the mailbox")


def repair():
    """Task 43: the model with the alert, then all three kinds, trained and compared by the real repair worker."""
    b, _ = demo_user()
    today = datetime.now(timezone.utc).date()
    days = {"from": str(today - timedelta(days=29)), "to": str(today)}

    def start(name, want=202, **more):
        m, v = sample(b, name)
        if name in REPAIRS and "invented" not in (m.get("description") or ""):
            fail(f"{name} does not say that its data is invented")
        return b.api(f"/v1/models/{m['id']}/versions/{v['id']}/repairs", "POST", want, dict(days, **more))

    def finished(job):
        r = until(300, "a finished repair", lambda: next(
            (x for x in [b.api(f"/v1/repairs/{job['id']}")] if x["status"] in ("completed", "failed")), None))
        return r

    if b.api("/v1/training-setting")["enabled"]:
        fail("training on stored data is allowed before anybody allowed it")
    start("sample-late-payment", want=409)
    b.api("/v1/training-setting", "PATCH", body={"enabled": True})

    # From the open alert to a better model, as its Repair button does.
    m, v = sample(b)
    if [(x["model_id"], x["model_version_id"]) for x in b.api("/v1/alerts?status=new")["alerts"]] != [(m["id"], v["id"])]:
        fail("the open alert does not lead to the sample model")
    done = {}
    jobs = {MODEL: finished(start(MODEL, target=REPAIRS[MODEL]))}  # alone: at most three may wait
    jobs.update({name: start(name, target=label) for name, label in REPAIRS.items() if name != MODEL})
    for name, job in jobs.items():
        r = done[name] = finished(job)
        if r["status"] != "completed" or r["result"]["best"] != "new_model":
            fail(f"{name}: {r['status']} {r.get('error_code')} {(r.get('result') or {}).get('best')}")
        now, new = [next(c["metrics"] for c in r["result"]["candidates"] if c["name"] == n) for n in ("current", "new_model")]
        measure = r["result"]["measure"]
        if (new[measure] >= now[measure]) if measure == "mae" else (new[measure] <= now[measure]):
            fail(f"{name}: called better with {measure} {new[measure]} against {now[measure]}")
        print(f"{name}: {measure} {now[measure]:.3f} now, {new[measure]:.3f} with the new model")

    # The honest answers: when a wrong "yes" costs next to nothing, always saying yes wins; three days of data are not enough.
    none = finished(start("sample-late-payment", costs={"missed_yes": 100, "false_yes": 5}))
    if none["status"] != "completed" or none["result"]["best"] is not None:
        fail(f"no better model expected: {none['status']} {(none.get('result') or {}).get('best')}")
    b.api(f"/v1/repairs/{none['id']}/approve", "POST", 409, {"candidate": "new_model", "version_label": "v9"})
    few = finished(start(MODEL, **{"from": str(today - timedelta(days=2))}))
    if few.get("error_code") != "not_enough_days":
        fail(f"three days of {MODEL}: {few['status']} {few.get('error_code')}")

    # A person decides: nothing to download before, a file and a new version after; a rejected one stays closed.
    r = done["sample-late-payment"]
    b.api(f"/v1/repairs/{r['id']}/model", want=409)
    r = b.api(f"/v1/repairs/{r['id']}/approve", "POST", body={"candidate": "new_model", "version_label": "v2"})
    m, _ = sample(b, "sample-late-payment", ("v1", "v2"))
    b.api(f"/v1/models/{m['id']}/versions/{r['created_version_id']}/baselines", "POST", 201,
          {"type": "rolling", "rolling_window_config": {"days": 7}})
    f = b.once("GET", f"{SITE}/v1/repairs/{r['id']}/model")
    if f.status != 200 or "attachment" not in (f.headers["Content-Disposition"] or "") or len(f.raw) != int(f.headers["Content-Length"]):
        fail(f"the model file: {f.status}, {len(f.raw)} bytes")
    with open(os.path.join(WORK, "model.onnx"), "wb") as out:
        out.write(f.raw)
    rejected = done["sample-house-price"]["id"]
    b.api(f"/v1/repairs/{rejected}/reject", "POST")
    b.api(f"/v1/repairs/{rejected}/approve", "POST", 409, {"candidate": "new_model", "version_label": "v2"})
    b.api(f"/v1/repairs/{rejected}/model", want=409)
    remember("repair", r["id"])
    print(f"off until allowed; no better model and too few days are said plainly; approved, saved as v2, {len(f.raw)} bytes downloaded")


def register(b, new):
    """Create account as a new person does; returns the password chosen."""
    page = b.go(SITE + "/auth/register")
    action = form_action(page, "registration")
    if not action:
        fail(f"Create account leads to {page.brief()}")
    if 'type="password"' in page.body:
        fail("the sign-up form asks for a password before the e-mail address is confirmed")
    page = b.go(action, {"email": new, "username": new, "firstName": "Vera", "lastName": "Visitor"})
    if page.url.startswith(SITE):
        fail("a new person gets in before confirming the e-mail address")
    mail = until(60, "the confirmation e-mail", lambda: mails(new))[0]
    text = b.once("GET", f"{MAIL}/api/v1/message/{mail['ID']}").json()["Text"]
    link = re.search(re.escape(KEYCLOAK) + r"/\S*action-token\S*", text)
    if not link:
        fail("the confirmation e-mail has no link to the demo's sign-in address")
    # With e-mail verification on, Keycloak asks for the password only now.
    page = b.go(link.group(0))
    action = form_action(page, "required-action")
    if not action or 'name="password-new"' not in page.body:
        fail(f"the link in the e-mail leads to {page.brief()}, not to choosing a password")
    password = "Pw-" + os.urandom(12).hex()
    page = b.go(action, {"password-new": password, "password-confirm": password})
    if page.url != SITE + "/":
        fail(f"choosing a password ended with {page.brief()}")
    return password


def create_account():
    b, new = Browser(), f"visitor-{os.urandom(4).hex()}@example.test"
    password = register(b, new)
    s = sign_in(b, new, password)
    if sign_in(Browser(), new, password)["tenant_id"] != s["tenant_id"]:
        fail("signing in again leads to another workspace")
    _, demo = demo_user()
    if s["role"] != "owner" or s["tenant_id"] == demo["tenant_id"] or b.api("/v1/models"):
        fail("the new person did not get an empty workspace of their own")
    print("Create account: form, confirmation e-mail, choosing a password, an empty workspace of one's own; signing in again works")


def kept():
    b, _ = demo_user()
    m, v = sample(b)
    was = remember("drift")
    now = {x["window_start"]: x for x in points(b, m, v, "amount", window="7d")}
    if now.get(was["last"]["window_start"]) != was["last"]:
        fail("the first day's last point is not the same after a restart")
    full = [x for x in now.values() if x["sample_count"] == 200 and x["window_start"] <= was["last"]["window_start"]]
    if len(full) < was["points"]:
        fail(f"{len(full)} of {was['points']} points left")
    ids = [x["id"] for x in b.api(f"/v1/alerts?model_id={m['id']}")["alerts"]]
    if ids != [remember("alert")]:
        fail(f"{len(ids)} alerts after a restart")
    for name in REPAIRS:
        sample(b, name, ("v1", "v2") if name == "sample-late-payment" else ("v1",))
    if b.api(f"/v1/repairs/{remember('repair')}")["decision"] != "approved":
        fail("the approved repair is not there after a restart")
    print("after stopping and starting again: the same charts, the same single alert and the approved repair, nothing written twice")


def limits():
    """Task 44: a limit set as on the Alerts page raises an alert, and a newly confirmed address receives it.
    After kept(): that check wants the sample's one alert only."""
    b, _ = demo_user()
    m, v = sample(b)
    rules, channels = f"/v1/models/{m['id']}/versions/{v['id']}/alert-rules", "/v1/notification-channels"
    if [(x["feature_name"], x["metric_type"], x["threshold"]) for x in b.api(rules)] != [("amount", "psi", 0.2)]:
        fail(f"limits at the start: {b.api(rules)}")
    first = b.api(channels)["channels"]
    if [(x["type"], x["verified"]) for x in first] != [("email", True)] or USER in json.dumps(first):
        fail(f"addresses at the start: {first}")

    # The address: not used before its code is entered, never shown in full.
    new = f"alerts-{os.urandom(4).hex()}@example.test"
    c = b.api(channels, "POST", 201, {"type": "email", "config": {"recipient": new}})
    b.api(f"{channels}/{c['id']}/verify", "POST", 202)
    mail = until(60, "the e-mail with the code", lambda: mails(new))[0]
    text = b.once("GET", f"{MAIL}/api/v1/message/{mail['ID']}").json()["Text"]
    code = re.search(r"code is: (\S+)", text)
    if not code:
        fail("the e-mail holds no code")
    wrong = ("A" if code.group(1)[0] != "A" else "B") + code.group(1)[1:]
    b.api(f"{channels}/{c['id']}/verify", "POST", 422, {"code": wrong})
    if [x["verified"] for x in b.api(channels)["channels"] if x["id"] == c["id"]] != [False]:
        fail("a wrong code confirms the address")
    b.api(f"{channels}/{c['id']}/verify", "POST", 200, {"code": code.group(1)})
    got = b.api(channels)["channels"]
    if [(x["id"], x["verified"]) for x in got] != [(c["id"], True), (first[0]["id"], True)] or new in json.dumps(got):
        fail(f"addresses after the code: {got}")

    # The limit: half of what the chart shows now, on a measure without one.
    value = points(b, m, v, "amount", "ks")[-1]["value"]
    draft = {"feature_name": "amount", "metric_type": "ks", "threshold": round(value / 2, 3), "comparison": "gt", "suppression_window": "24h"}
    r = b.api(rules, "POST", 201, draft)
    raised = until(900, "an alert of the new limit", lambda: next(
        (x for x in b.api("/v1/alerts?status=new")["alerts"] if x["alert_rule_id"] == r["id"]), None))
    for to in (new, USER):
        alert_mail(to, m["name"], v["version_label"], "Measure: KS", f"Limit: {draft['threshold']}")

    # It has raised an alert, so it can only be turned off; an unused one can be deleted.
    b.api(f"{rules}/{r['id']}", "DELETE", 409)
    if b.api(f"{rules}/{r['id']}", "PATCH", body={"enabled": False})["enabled"]:
        fail("the limit is still on")
    unused = b.api(rules, "POST", 201, dict(draft, feature_name="account_age_days", threshold=1))
    b.api(f"{rules}/{unused['id']}", "DELETE", 204)
    b.api(f"{channels}/{c['id']}", "DELETE", 204)
    if [x["id"] for x in b.api(channels)["channels"]] != [first[0]["id"]] or len(b.api(rules)) != 2:
        fail("the removed address or limit is still listed")
    print(f"a limit of {draft['threshold']} on amount raised an alert at {raised['last_observed_value']:.3f}; both confirmed addresses received it")


def settings():
    """Task 45: a key made as on the Settings page sends data, is replaced and revoked;
    an invited person joins, gets another role and is removed."""
    b, me = demo_user()
    m, v = sample(b)
    keys, team = "/v1/api-keys", "/v1/users"
    mine = {"model_id": m["id"], "model_version_id": v["id"]}
    value = {"number": 1, "string": "text", "boolean": True}
    row = {k: {n: value[t] for n, t in v[s].items()} for k, s in (("features", "feature_schema"), ("prediction", "prediction_schema"))}
    drift_of = f"/v1/models/{m['id']}/versions/{v['id']}/drift?window=1h"

    def with_key(k, path="/v1/predictions", events=(row,)):
        """The status only: a key is never printed."""
        read = path != "/v1/predictions"
        return Browser().once("GET" if read else "POST", SITE + path, body=None if read else json.dumps(dict(mine, events=list(events))),
                              headers={"X-Api-Key": k["key"], "Content-Type": "application/json"}).status

    def listed():
        r = b.api(keys)
        if any(k["key"] in json.dumps(r) for k in made):
            fail("the list holds a key")
        return [(k["id"], k["scopes"], k["status"]) for k in r["api_keys"]]

    # A key to send data: used, replaced (both work), the old one revoked.
    made = []
    start = listed()
    if [(s, st) for _, s, st in start] != [(["ingest", "query:read"], "active")]:
        fail(f"keys at the start: {start}")
    made.append(b.api(keys, "POST", 201, {"scopes": ["ingest"]}))
    got = with_key(made[0]), with_key(made[0], drift_of)
    if got != (202, 403):
        fail(f"a key to send data: {got[0]} for sending, {got[1]} for reading")
    made.append(b.api(f"{keys}/{made[0]['id']}/rotate", "POST", 201))
    with open(os.path.join(WORK, ".made-keys"), "w", encoding="utf-8") as f:
        f.writelines(k["key"] + "\n" for k in made)
    left = at(made[1]["revokes_previous_at"]) - datetime.now(timezone.utc)
    if not timedelta(hours=23) < left <= timedelta(hours=24):
        fail(f"the replaced key works for another {left}")
    if [with_key(k) for k in made] != [202, 202]:
        fail("the new or the replaced key does not work")
    if listed() != [(made[1]["id"], ["ingest"], "active"), (made[0]["id"], ["ingest"], "rotating")] + start:
        fail(f"keys after the replacement: {listed()}")
    b.api(f"{keys}/{made[0]['id']}/rotate", "POST", 409)
    b.api(f"{keys}/{made[0]['id']}", "DELETE", 204)
    revoked = time.monotonic()
    if listed()[1][2] != "revoked":
        fail(f"keys after the revocation: {listed()}")

    # A person: invited, not in before signing up, then in this workspace with the role given.
    def people():
        return [(u["email"], u["role"], u["status"]) for u in b.api(team)["users"]]

    owner = [(USER, "owner", "active")]
    if people() != owner:
        fail(f"the team at the start: {people()}")
    new = f"colleague-{os.urandom(4).hex()}@example.test"
    p = b.api(f"{team}/invite", "POST", 201, {"email": new, "role": "viewer"})
    b.api(f"{team}/invite", "POST", 409, {"email": new, "role": "admin"})
    if people() != [(new, "viewer", "invited")] + owner:
        fail(f"the team after the invitation: {people()}")
    c = Browser()
    password = register(c, new)
    s = sign_in(c, new, password)
    if (s["tenant_id"], s["role"]) != (me["tenant_id"], "viewer") or people() != [(new, "viewer", "active")] + owner:
        fail(f"the invited person is {s['role']} of {'this' if s['tenant_id'] == me['tenant_id'] else 'another'} workspace; the team: {people()}")
    sample(c)
    c.api(keys, want=403)
    c.api(team, want=403)
    b.api(f"{team}/{p['id']}/role", "PATCH", body={"role": "ml_engineer"})
    c = Browser()
    if sign_in(c, new, password)["role"] != "ml_engineer":
        fail("the new role is not there at the next sign-in")
    if len(c.api(keys)["api_keys"]) != 3:
        fail("an ML engineer does not see the keys")
    c.api(keys, "POST", 403, {"scopes": ["ingest"]})
    c.api(team, want=403)
    owner_id = next(u["id"] for u in b.api(team)["users"] if u["email"] == USER)
    b.api(f"{team}/{owner_id}", "DELETE", 409)
    b.api(f"{team}/{p['id']}", "DELETE", 204)
    if people() != owner or sign_in(Browser(), new, password)["tenant_id"] == me["tenant_id"]:
        fail("the removed person is still in the team")

    # As the page says: a revoked key stops within 5 minutes. No event is sent: 400 while the key is still known.
    until(330 - (time.monotonic() - revoked), "the revoked key is refused", lambda: with_key(made[0], events=()) == 401)
    if with_key(made[1]) != 202:
        fail("the new key stopped with the old one")
    print(f"a key sent data, was replaced and stopped {time.monotonic() - revoked:.0f} seconds after it was revoked; "
          "an invited person joined, got another role and was removed")


# Runs in the repair worker's container, which can read what is stored.
ANSWERS = """
import os, sys
from batch_worker.archive import ArchiveReader, s3_filesystem
e = os.environ
r = ArchiveReader(s3_filesystem(e["ARCHIVE_S3_ENDPOINT"], "us-east-1", e["ARCHIVE_S3_ACCESS_KEY_ID"], e["ARCHIVE_S3_SECRET_ACCESS_KEY"]), e["ARCHIVE_BUCKET"])
for x in r.read(sys.argv[1], r._files(f"{e['ARCHIVE_BUCKET']}/ground_truth/tenant_id={sys.argv[1]}"), ["tenant_id", "prediction_event_id"]):
    print(x["prediction_event_id"])
"""


def stored_answers(tenant):
    """The predictions whose correct answer was sent later, and is stored (Task 47)."""
    r = subprocess.run(["docker", "exec", "fddp-demo-repair-worker-1", "python", "-c", ANSWERS, tenant], capture_output=True, text=True, timeout=120)
    if r.returncode:
        print("the stored answers could not be read:", r.stderr[-300:])
    return r.stdout.split()


def library():
    """Task 46: the installed Python library sends to a model of its own, with a key made as on the Settings page."""
    b, me = demo_user()
    m = b.api("/v1/models", "POST", 201, {"name": f"library-{os.urandom(4).hex()}"})
    v = b.api(f"/v1/models/{m['id']}/versions", "POST", 201, {
        "version_label": "v1", "feature_schema": {"amount": "number", "shop": "string", "online": "boolean"}, "prediction_schema": {"is_fraud": "boolean"}})
    key = b.api("/v1/api-keys", "POST", 201, {"scopes": ["ingest"]})
    with open(os.path.join(WORK, ".made-keys"), "a", encoding="utf-8") as f:
        f.write(key["key"] + "\n")
    rows = os.path.join(WORK, "library.csv")
    with open(rows, "w", encoding="utf-8") as f:
        f.write("features.amount,features.shop,features.online,prediction.is_fraud,ground_truth.is_fraud\n"
                "12.5,books,true,false,false\n99,toys,false,true,\na lot,toys,false,true,true\n")
    program = os.path.join(os.path.dirname(os.path.abspath(__file__)), "library_demo.py")
    r = subprocess.run([os.environ["LIBRARY_PYTHON"], "-I", program, SITE, m["id"], v["id"], rows],
                       env=dict(os.environ, FDDP_API_KEY=key["key"]), capture_output=True, text=True, timeout=600)
    if key["key"] in r.stdout + r.stderr:
        fail("the program's output holds the key")
    if r.returncode or r.stderr:
        fail(f"the program ended with {r.returncode}: {r.stderr[-1500:]}")
    got = json.loads(r.stdout)
    want = {"receipts": 3004, "problems": ["amount must be a number, not text", "online is missing"],
            "file": [2, 1, ["Row 3: amount must be a number"]]}
    if {k: got[k] for k in want} != want:
        fail(f"{got}, want {want}")
    # A key may send 400 at once, then 200 a second: the gateway said "wait", and the library alone waited.
    if got["asked"] > 1 or not got["waits"]:
        fail(f"3,000 in the background: {got['asked']:.2f} seconds to ask, {got['sent']:.1f} to send, told to wait {got['waits']} times")
    b.api(f"/v1/api-keys/{key['id']}", "DELETE", 204)
    until(150, "the correct answer that was sent later is stored", lambda: got["answered_later"] in stored_answers(me["tenant_id"]))
    print(f"the correct answer sent later is stored; 3,004 predictions sent, each with its own receipt; the program spent {got['asked'] * 1000:.0f} ms on 3,000 of them, "
          f"which the site took in {got['sent']:.1f} seconds at its speed limit, saying 'wait' {got['waits']} times; a file: 2 rows accepted, 1 rejected")


def operator(*args, want=0):
    """The operator's command, as the README gives it (Task 40): what it printed."""
    r = subprocess.run(["docker", "compose", "-f", "tools/local-dev-stack/docker-compose.demo.yml", "run", "--rm", "-T", "workspace", *args],
                       capture_output=True, text=True, timeout=900)
    if r.returncode != want:
        fail(f"workspace {' '.join(args)} ended with {r.returncode}, want {want}: {(r.stdout + r.stderr)[-1500:]}")
    return r.stdout + r.stderr


def checked(out, tenant):
    """Status, people and predictions of one workspace, as `check` shows them."""
    row = [x.split() for x in out.splitlines() if x.startswith(tenant)]
    if len(row) != 1:
        fail(f"the workspace is shown {len(row)} times")
    return row[0][1], int(row[0][2]), int(row[0][3])


def workspace():
    """Task 40: the operator suspends and resumes a new person's own workspace; the demo's is not touched."""
    b, new = Browser(), f"workspace-{os.urandom(4).hex()}@example.test"
    password = register(b, new)
    mine = sign_in(b, new, password)["tenant_id"]
    demo, me = demo_user()
    key = b.api("/v1/api-keys", "POST", 201, {"scopes": ["ingest"]})["key"]
    with open(os.path.join(WORK, ".made-keys"), "a", encoding="utf-8") as f:
        f.write(key + "\n")

    def answers():
        """For the person, and for the key: nothing is sent, so 400 means that the key is accepted."""
        return (b.once("GET", SITE + "/v1/tenant").status,
                Browser().once("POST", SITE + "/v1/predictions", body="{}", headers={"X-Api-Key": key, "Content-Type": "application/json"}).status)

    if answers() != (200, 400):
        fail(f"before: {answers()}")
    every = operator("check")
    if checked(every, mine) != ("active", 1, 0) or checked(every, me["tenant_id"])[:2] != ("active", 1):
        fail(f"check: {checked(every, mine)}, the demo's {checked(every, me['tenant_id'])}")
    operator("suspend", "00000000-0000-4000-8000-000000000000", want=1)

    if " is suspended. " not in operator("suspend", mine):
        fail("the command does not say that the workspace is suspended")
    t = time.monotonic()
    until(40, "the person and the key are refused", lambda: answers() == (401, 401))
    refused = time.monotonic() - t
    one = operator("check", mine)
    if checked(one, mine) != ("suspended", 1, 0) or me["tenant_id"] in one:
        fail(f"check of the suspended workspace: {checked(one, mine)}")
    c = Browser()
    page = c.go(form_action(c.go(SITE + "/auth/login"), "authenticate"), {"username": new, "password": password, "credentialId": ""})
    if page.url != SITE + "/?signin=no-access" or c.once("GET", SITE + "/auth/session").status == 200:
        fail(f"signing in to the suspended workspace ended with {page.brief()}")
    demo.api("/v1/tenant")

    if " is active. " not in operator("resume", mine) or "already active" not in operator("resume", mine):
        fail("the command does not say that the workspace is active")
    until(40, "the key is accepted again", lambda: answers()[1] == 400)
    c = Browser()
    if sign_in(c, new, password)["tenant_id"] != mine:
        fail("the person is not back in the workspace")
    until(40, "the person is allowed again", lambda: c.once("GET", SITE + "/v1/tenant").status == 200)  # each service remembers for itself
    if c.api("/v1/tenant")["id"] != mine:
        fail("the person sees another workspace")
    log = subprocess.run(["docker", "exec", "fddp-demo-postgres-1", "psql", "-U", "fddp_dev", "-d", "fddp", "-tAc",
                          f"SELECT action FROM audit_outbox WHERE tenant_id = '{mine}' AND resource_type = 'tenant' ORDER BY seq"],
                         capture_output=True, text=True, timeout=60)
    if log.stdout.split() != ["tenant.suspended", "tenant.resumed"]:
        fail(f"activity log: {log.stdout.split()} {log.stderr[-300:]}")
    print(f"a workspace was suspended (its person and its key refused after {refused:.0f} seconds, no sign-in, the demo's own untouched) "
          "and resumed; both are in the activity log")


def inside(part, *command):
    """What a command in one of the demo's containers prints, word by word."""
    r = subprocess.run(["docker", "exec", f"fddp-demo-{part}-1", *command], capture_output=True, text=True, timeout=120)
    if r.returncode:
        fail(f"{part}: {command[0]}: {r.stderr[-500:]}")
    return r.stdout.split()


def holds(tenant):
    """How much there is of one workspace: rows in every table that says whose a row is, and stored files."""
    found = {}
    for part, db in (("postgres", "fddp"), ("timescaledb", "fddp_metrics")):
        psql = [part, "psql", "-U", "fddp_dev", "-d", db, "-XtAc"]
        tables = inside(*psql, "SELECT relname FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid WHERE a.attname = 'tenant_id' "
                               "AND NOT a.attisdropped AND c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')")
        found.update(x.split("=") for x in inside(*psql, " UNION ALL ".join(f"SELECT '{t}=' || count(*) FROM {t} WHERE tenant_id::text = '{tenant}'" for t in tables)))
    found = {t: int(n) for t, n in found.items()}
    # Not where the storage keeps what it is just writing: a file that disappears there would end the search with an error.
    return dict(found, files=len(inside("minio", "find", "/data", "-path", "/data/.minio.sys", "-prune", "-o", "-type", "f", "-path", f"*{tenant}*", "-print")))


def delete_workspace():
    """Task 47: the operator deletes a new person's workspace with everything in it; the demo's is not touched."""
    b, new = Browser(), f"delete-{os.urandom(4).hex()}@example.test"
    password = register(b, new)
    mine = sign_in(b, new, password)["tenant_id"]
    demo, me = demo_user()
    m = b.api("/v1/models", "POST", 201, {"name": "goes-away"})
    v = b.api(f"/v1/models/{m['id']}/versions", "POST", 201, {
        "version_label": "v1", "feature_schema": {"amount": "number"}, "prediction_schema": {"is_fraud": "boolean"}})
    b.api(f"/v1/models/{m['id']}/versions/{v['id']}/alert-rules", "POST", 201,
          {"feature_name": "amount", "metric_type": "psi", "threshold": 0.2, "comparison": "gt", "suppression_window": "24h"})
    key = b.api("/v1/api-keys", "POST", 201, {"scopes": ["ingest"]})["key"]
    with open(os.path.join(WORK, ".made-keys"), "a", encoding="utf-8") as f:
        f.write(key + "\n")

    def send(path, **body):
        return Browser().once("POST", SITE + path, body=json.dumps(dict(body, model_id=m["id"], model_version_id=v["id"])),
                              headers={"X-Api-Key": key, "Content-Type": "application/json"})

    def predict(amount):
        return send("/v1/predictions", events=[{"features": {"amount": amount}, "prediction": {"is_fraud": False}}])

    sent = [predict(n) for n in range(20)]
    if [r.status for r in sent] != [202] * 20 or send("/v1/ground-truth", event_id=sent[0].json()["event_id"], labels={"is_fraud": True}).status != 202:
        fail(f"sending: {[r.status for r in sent]}")
    inside("timescaledb", "psql", "-U", "fddp_dev", "-d", "fddp_metrics", "-XtAc", "INSERT INTO drift_metrics (tenant_id, model_version_id, feature_name, metric_type, "
           f"window_start, window_end, value, sample_count, computed_by) VALUES ('{mine}', '{v['id']}', 'amount', 'psi', now() - interval '5 minutes', now(), 0.1, 20, 'stream')")
    # At the queue's end when the deletion starts: a late record would bring the workspace's folder back.
    until(240, "its predictions and the correct answer are stored", lambda: holds(mine)["files"] >= 2)
    predict(21)

    had = holds(mine)
    shown = operator("delete", mine)
    if new not in shown or "Nothing was deleted" not in shown or b.once("GET", SITE + "/v1/tenant").status != 200:
        fail(f"without yes: {shown[-800:]}")
    if [t for t in ("models", "model_versions", "alert_rules", "api_keys", "users", "audit_outbox", "drift_metrics") if not had[t]]:
        fail(f"before: {had}")
    kept = ("models", "model_versions", "baselines", "alert_rules", "users", "api_keys", "notification_channels", "repair_jobs", "training_settings")
    before = holds(me["tenant_id"])

    t = time.monotonic()
    said = operator("delete", mine, "yes")
    took = time.monotonic() - t
    if "The workspace is deleted. Nothing of it was found afterwards." not in said or new in said:
        fail(f"the command said: {said[-800:]}")
    left = {k: n for k, n in holds(mine).items() if n}
    if left:
        fail(f"left of the workspace: {left}")
    refused = b.once("GET", SITE + "/v1/tenant").status, predict(1).status
    if refused != (401, 401):
        fail(f"its person and its key get {refused}")
    c = Browser()
    page = c.go(form_action(c.go(SITE + "/auth/login"), "authenticate"), {"username": new, "password": password, "credentialId": ""})
    if not page.url.startswith(KEYCLOAK + "/") or "Wrong e-mail address or password." not in html.unescape(page.body):
        fail(f"signing in with the deleted account ended with {page.brief()}")
    if "there is no workspace with this ID" not in operator("check", mine, want=1):
        fail("the workspace is still listed")
    after = holds(me["tenant_id"])
    if {k: before[k] for k in kept} != {k: after[k] for k in kept} or after["files"] < before["files"] or demo.api("/v1/tenant")["id"] != me["tenant_id"]:
        fail(f"the demo's workspace: before {before}, after {after}")
    print(f"a workspace with {had['files']} files and rows in {sum(1 for k, n in had.items() if n and k != 'files')} tables was deleted in {took:.0f} seconds: "
          "nothing of it is left, its person and key are refused, and the demo's own is as it was")


def compose(*args):
    r = subprocess.run(["docker", "compose", "-f", "tools/local-dev-stack/docker-compose.demo.yml", *args], capture_output=True, text=True, timeout=300)
    if r.returncode:
        fail(f"docker compose {' '.join(args)}: {r.stderr[-500:]}")


def health():
    """Task 42: the operator's Health page; nobody else gets it; a stopped program is shown and e-mailed, and so is its return."""
    b, me = demo_user()
    if me.get("operator") is not True:
        fail("the demo user is not the operator")
    page = "/auth/operator/health"

    def well():
        x = b.api(page)
        return x if x["programs"] and all(p["running"] for p in x["programs"]) and not x["warnings"] else None

    h = until(120, "everything is working", well)
    names = [p["name"] for p in h["programs"]]
    if names != ["Drift calculation", "Prediction storage", "Limit check", "Alert routing", "Alert delivery", "Correct answer storage"] or h["late_after_seconds"] != 600:
        fail(f"the page shows {names}, late after {h['late_after_seconds']} seconds")
    # The graphs: a point every five minutes since this start; the sample data keeps arriving.
    until(660, "a point with predictions on the graphs", lambda: any(p["received"] > 0 and p["delay_seconds"] >= 0 for p in b.api(page)["points"]))

    other, new = Browser(), f"health-{os.urandom(4).hex()}@example.test"
    if "operator" in sign_in(other, new, register(other, new)):
        fail("another person is the operator")
    got = other.once("GET", SITE + page).status, Browser().once("GET", SITE + page).status
    if got != (403, 401):
        fail(f"another person gets {got[0]}, a visitor {got[1]}")

    stopped, solved = "Drift calculation is not running.", "Solved: Drift calculation is not running."

    def mailed(text):
        return sum(x["Subject"] == "Feature Drift: " + text for x in mails(USER))

    before = mailed(stopped), mailed(solved)
    compose("stop", "stream-worker")
    t = time.monotonic()
    try:
        until(240, "the warning", lambda: [w["text"] for w in b.api(page)["warnings"]] == [stopped])
        shown = time.monotonic() - t
        if [p["running"] for p in b.api(page)["programs"]] != [False, True, True, True, True, True]:
            fail("the table does not show which program is stopped")
        until(60, "the warning's e-mail", lambda: mailed(stopped) == before[0] + 1)
    finally:
        compose("start", "stream-worker")
    until(240, "the warning is solved", lambda: b.api(page)["warnings"] == [])
    until(60, "the e-mail that it is solved", lambda: mailed(solved) == before[1] + 1)
    if mailed(stopped) != before[0] + 1:
        fail("the warning was e-mailed twice")
    print(f"only the operator gets the Health page; a stopped program was shown and e-mailed after {shown:.0f} seconds, and so was its return")


def full():
    b, me = demo_user()
    m, v = sample(b)
    acc = until(600, "Accuracy", lambda: [x for x in series(b, m, v, window="7d", resolution="1d", metric_type="accuracy")
                                          if x["computed_by"] == "batch" and x["points"]])
    values = [round(p["value"], 3) for x in acc for p in x["points"]]
    if len(values) != 2 or not all(0.8 < a < 1 for a in values):  # the last two nights
        fail(f"accuracy {values}")
    b.api(f"/v1/models/{m['id']}/versions/{v['id']}/reprocess-jobs")
    before = until(120, "counted predictions", lambda: b.api("/v1/usage")["predictions_ingested"])
    shown = checked(operator("check", me["tenant_id"]), me["tenant_id"])[2]  # Task 40
    after = b.api("/v1/usage")["predictions_ingested"]
    if not before <= shown <= after:
        fail(f"the operator sees {shown} predictions this month, the usage page {before} to {after}")
    b.api("/v1/audit-log")
    print(f"with everything on: accuracy {values}; {shown} predictions this month; reprocess jobs, usage and the audit log answer")


if __name__ == "__main__":
    {f.__name__: f for f in (signin, model, drift, live, alert, repair, create_account, kept, limits, settings, library, workspace, delete_workspace, health, full)}[sys.argv[1]]()
