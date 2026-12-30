"""online_e2e.py <check> (Task 47): uses the online version as visitors, a company and the operator would.

online-e2e.sh calls it, against infra/single-server on this machine: https with
the test's own certificate authority, and a test mailbox that wants a login. The
names of the site exist only here; every connection goes to this computer.
Standard library only. Exit 0 when the check holds. Passwords are never printed.
"""
import concurrent.futures
import html
import http.client
import ipaddress
import itertools
import json
import os
import random
import re
import secrets
import shutil
import socket
import ssl
import subprocess
import sys
import time
import urllib.parse
from datetime import datetime, timedelta, timezone

SITE = os.environ["ONLINE_SITE"].rstrip("/")  # https://<site>[:port]
SIGN_IN = os.environ["ONLINE_SIGN_IN"].rstrip("/")  # https://auth.<site>[:port]
PLAIN = os.environ.get("ONLINE_HTTP", SITE.replace("https://", "http://", 1)).rstrip("/")  # the site without encryption
MAIL = os.environ["ONLINE_MAIL"].rstrip("/")  # the test mailbox's web address
CA = os.environ["ONLINE_CA"]
WORK = os.environ["ONLINE_WORK"]
MAIL_FROM = os.environ["ONLINE_MAIL_FROM"]
SERVER = os.environ.get("ONLINE_SERVER", "127.0.0.1")  # where the site's names lead to
FOLDER = os.environ.get("ONLINE_FOLDER", "")  # where the command `site` is
OPERATOR = os.environ.get("ONLINE_OPERATOR", "operator@example.test")
VISITORS = ipaddress.ip_network(os.environ.get("ONLINE_VISITORS", "127.0.0.0/8"))  # this computer may use all of them as its own
NAME = "Feature Drift"

_numbers = itertools.count(int(os.environ.get("ONLINE_VISITOR_FROM") or random.randrange(10, VISITORS.num_addresses - 500)))


def visitor():
    """An internet address from which nobody has used the site yet: the limits count by address."""
    return str(VISITORS[next(_numbers)])


HOME = visitor()  # of everybody in a check who is not given another


def fail(msg):
    sys.exit("FAIL: " + msg)


def check(ok, msg):
    if not ok:
        fail(msg)


def until(seconds, what, f):
    end = time.monotonic() + seconds
    while True:
        r = f()
        if r:
            return r
        check(time.monotonic() < end, f"{what}: not within {seconds} seconds")
        time.sleep(2)


def secret(value):
    """Notes a password or a key that a check has made: at the end, no log may hold it."""
    with open(os.path.join(WORK, ".secrets"), "a", encoding="utf-8") as f:
        f.write(value + "\n")
    return value


def remember(name, value=None):
    """Keeps a value for a later check, or gives it back."""
    path = os.path.join(WORK, name + ".json")
    if value is None:
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    with open(path + ".new", "w", encoding="utf-8") as f:
        json.dump(value, f)
    os.replace(path + ".new", path)
    return value


class Reply:
    def __init__(self, url, status, headers, raw):
        self.url, self.status, self.headers, self.raw, self.body = url, status, headers, raw, raw.decode("utf-8", "replace")

    def json(self):
        return json.loads(self.body)

    def title(self):
        m = re.search(r"(?s)<title>(.*?)</title>", self.body)
        return html.unescape(m.group(1)).strip() if m else ""

    def text(self):
        """What a person reads: no head, scripts or styles, and not the hidden field."""
        body = re.sub(r"(?s)<(script|style|head)\b.*?</\1>", " ", self.body)
        body = re.sub(r'(?s)<label for="website".*?</label>', " ", body)
        shown = [html.unescape(v) for v in re.findall(r'<input[^>]*type="submit"[^>]*value="([^"]*)"', body)]
        return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", body)) + " " + " ".join(shown)).strip()

    def brief(self):
        return f"{self.status} at {self.url.split('?')[0]} ({self.title()}): {self.text()[:300]}"


class Browser:
    """One visitor: cookies per site, redirects followed one by one, certificates checked."""

    def __init__(self, address=None):
        self.jar, self.address = {}, address or HOME

    def once(self, method, url, form=None, body=None, headers=None):
        u = urllib.parse.urlsplit(url)
        known = {urllib.parse.urlsplit(x).hostname for x in (SITE, SIGN_IN, MAIL)}
        check(u.hostname in known, f"the site leads to another computer: {u.hostname}")
        h = dict(headers or {}, Host=u.netloc)
        cookies = self.jar.setdefault(u.hostname, {})
        if cookies:
            h["Cookie"] = "; ".join(f"{k}={v}" for k, v in cookies.items())
        if form is not None:
            body, h["Content-Type"] = urllib.parse.urlencode(form), "application/x-www-form-urlencoded"
        port = u.port or (443 if u.scheme == "https" else 80)
        if url.startswith(MAIL + "/"):
            c = http.client.HTTPConnection(u.hostname, port, timeout=60)
        else:
            c = http.client.HTTPConnection(SERVER, port, timeout=60, source_address=(self.address, 0))
            if u.scheme == "https":
                c.sock = ssl.create_default_context(cafile=CA).wrap_socket(
                    socket.create_connection((SERVER, port), timeout=60, source_address=(self.address, 0)), server_hostname=u.hostname)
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
            if r.status not in (301, 302, 303, 307, 308):
                return r
            r = self.once("GET", urllib.parse.urljoin(r.url, r.headers["Location"]))
        fail("too many redirects")

    def api(self, path, method="GET", want=200, body=None):
        """What a page of the site asks for the person who is signed in."""
        r = self.once(method, SITE + path, body=None if body is None else json.dumps(body), headers={"Origin": SITE, "Content-Type": "application/json"})
        check(r.status == want, f"{method} {path.split('?')[0]}: {r.status}, want {want}: {r.body[:300]}")
        return r.json() if r.body else None

    def session(self):
        """Who the site says is signed in, or None."""
        r = self.once("GET", SITE + "/auth/session")
        check(r.status in (200, 401), f"/auth/session: {r.status}")
        return r.json() if r.status == 200 else None


def form_action(page, kind):
    m = re.search(r'(?s)<form[^>]*\baction="([^"]*login-actions/' + kind + r'[^"]*)"', page.body)
    return html.unescape(m.group(1)) if m else None


def link_to(page, text):
    """The address behind a link with this text."""
    for href, inner in re.findall(r'(?s)<a\b[^>]*\bhref="([^"]*)"[^>]*>(.*?)</a>', page.body):
        if text in re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", inner))):
            return urllib.parse.urljoin(page.url, html.unescape(href))
    fail(f"no link {text!r} on the page: {page.brief()}")


# ---- the mailbox ----
def mails(to):
    return Browser().once("GET", f"{MAIL}/api/v1/search?" + urllib.parse.urlencode({"query": f'to:"{to}"'})).json()["messages"]


def newest_mail(to, count, seconds=60):
    """The newest e-mail to this person, once there are count of them."""
    for _ in range(seconds * 2):
        found = mails(to)
        if len(found) >= count:
            return Browser().once("GET", f"{MAIL}/api/v1/message/{found[0]['ID']}").json()
        time.sleep(0.5)
    fail(f"e-mail number {count} did not arrive within {seconds} seconds")


def mail_link(m):
    found = re.search(re.escape(SIGN_IN) + r"/\S*action-token\S*", m["Text"])
    check(found, f"the e-mail {m['Subject']!r} has no link to {SIGN_IN}")
    check(html.escape(found.group(0)) in m["HTML"] or found.group(0) in m["HTML"], f"the link of {m['Subject']!r} is not in its HTML part")
    return found.group(0)


# ---- people ----
def new_person(kind):
    return f"{kind}-{secrets.token_hex(4)}@example.test"


def new_password():
    return secret("Pw " + secrets.token_urlsafe(12))


def register(b, email, **more):
    """Fills in the sign-up form and returns the next page."""
    page = b.go(SITE + "/auth/register")
    action = form_action(page, "registration")
    check(action and page.url.startswith(SIGN_IN + "/"), f"no sign-up form: {page.brief()}")
    return b.go(action, dict({"email": email, "firstName": "Vera", "lastName": "Visitor"}, **more))


def choose_password(b, page, password):
    action = form_action(page, "required-action")
    check(action, f"no page to choose a password: {page.brief()}")
    check("other devices" not in page.text(), "the page asks a question about other devices")
    given = dict(re.findall(r'<input type="hidden" name="([^"]+)" value="([^"]*)"', page.body))
    return b.go(action, {**given, "password-new": password, "password-confirm": password})


def person(kind, address=None, email=None):
    """A new person who has confirmed the address and is signed in: browser, e-mail, password."""
    b, email, password = Browser(address), email or new_person(kind), new_password()
    register(b, email)
    page = choose_password(b, b.go(mail_link(newest_mail(email, 1))), password)
    check(page.url == SITE + "/" and b.session(), f"signing up ended with {page.brief()}")
    return b, email, password


def sign_in(b, email, password):
    page = b.go(SITE + "/auth/login")
    action = form_action(page, "authenticate")
    check(action, f"no sign-in form: {page.brief()}")
    return b.go(action, {"username": email, "password": password, "credentialId": ""})


# ---- the checks ----
FOREIGN = re.compile(r"keycloak|\bfddp\b|red ?hat|\brealm\b|client id", re.I)


def look(page, title, *texts, status=200):
    """A sign-in page carries the site's name, leads back to it, and names none of the software behind it."""
    shown = page.text()
    check(page.status == status, page.brief())
    check(re.search(r'<div id="kc-header-wrapper"[^>]*><a href="' + re.escape(SITE) + r'/"[^>]*>' + NAME + "</a>", page.body), "the header does not lead back to the site")
    check(NAME in page.title(), f"the page title is {page.title()!r}")
    named = FOREIGN.search(page.title() + " " + shown)
    check(not named, f"the page names the software behind it: {named and named.group(0)!r}")
    for t in (title, *texts):
        check(t in shown, f"{t!r} is not on the page: {shown[:500]}")
    icon = re.search(r'<link rel="icon"[^>]*href="([^"]+)"', page.body)
    check(icon, "the page has no tab icon")
    r = Browser().once("GET", urllib.parse.urljoin(page.url, html.unescape(icon.group(1))))
    check(r.status == 200 and "<svg" in r.body, f"the tab icon: {r.status}")


def pages():
    """The sign-in pages in the order a person meets them: the name, the icon, clear words, a way back."""
    b = Browser()
    page = b.go(SITE + "/auth/login")
    look(page, "Sign in", "E-mail address", "Password", "Forgot password?", "Create account")
    register_page = b.go(link_to(page, "Create account"))
    look(register_page, "Create your account", "E-mail address", "First name", "Last name", "Back to sign in", "Privacy")
    check(link_to(register_page, "Privacy") == SITE + "/privacy", "the privacy link leads elsewhere")
    forgot = b.go(link_to(b.go(SITE + "/auth/login"), "Forgot password?"))
    look(forgot, "Forgot your password?", "Enter your e-mail address.", "Continue")
    wrong = sign_in(Browser(), new_person("nobody"), new_password())
    look(wrong, "Sign in", "Wrong e-mail address or password.")
    broken = Browser().go(SIGN_IN + "/realms/fddp/login-actions/action-token?key=cut-off-by-a-mail-program")
    look(broken, "This did not work", "Start again", status=400)
    print("sign-in, create account, forgot password, a wrong password and a broken link: own name, own words, tab icon, a way back")


def signup():
    """A new person: form, e-mail, link, password rules, signed in to a workspace of their own."""
    b, email = Browser(), new_person("new")
    page = register(b, email)
    look(page, "Confirm your e-mail address", email, "to send it again")
    m = newest_mail(email, 1)
    check(m["Subject"] == "Confirm your e-mail address" and m["From"]["Address"] == MAIL_FROM and m["From"]["Name"] == NAME, f"{m['Subject']!r} from {m['From']}")
    check(not FOREIGN.search(m["Text"].replace(mail_link(m), "")), f"the e-mail names the software behind it: {m['Text'][:300]}")
    check("24 hours" in m["Text"] or "1 day" in m["Text"], f"the e-mail does not say how long its link works: {m['Text'][-200:]}")
    page = b.go(mail_link(m))
    look(page, "Choose your password", "at least 10 characters")
    for password, answer in (("Short-1", "Use at least 10 characters."), (email, "must not be your e-mail address"),
                             ("x" + email + "x", "must not contain your e-mail address"), ("password123", "too common"),
                             ("b" * 129, "Use at most 128 characters.")):
        page = choose_password(b, page, password)
        check(answer in page.text(), f"a password of {len(password)} characters: {answer!r} is not in {page.brief()}")
        check(b.session() is None, "signed in without an accepted password")
    page = choose_password(b, page, new_password())
    check(page.url == SITE + "/", f"after choosing a password: {page.brief()}")
    s = b.session()
    check(s and s["role"] == "owner" and s.get("email", email) == email, f"the session: {s}")
    again = register(Browser(), email)
    check("already has an account" in again.text(), f"signing up twice: {again.brief()}")
    print(f"signed up, e-mail confirmed, 5 weak passwords refused, signed in as {s['role']} of a new workspace")


def other_browser():
    """The link of the sign-up e-mail opened on another device, and opened twice."""
    email, password = new_person("phone"), new_password()
    register(Browser(), email)
    link, b = mail_link(newest_mail(email, 1)), Browser()
    page = b.go(link)
    look(page, "Confirm your e-mail address", email, "Continue")
    page = b.go(link_to(page, "Continue"))
    look(page, "Choose your password")
    page = choose_password(b, page, password)
    look(page, "Your password is saved", "Go to Feature Drift")
    check(link_to(page, "Go to Feature Drift") == SITE + "/", "the way back to the site is wrong")
    page = sign_in(Browser(), email, password)
    check(page.url == SITE + "/", f"signing in afterwards: {page.brief()}")
    look(b.go(link), "already confirmed")
    print("the link works in another browser, leads back to the site, and says so when it is used twice")


def forgot():
    """Forgot password: the e-mail, a new password; the old one and every old session stop working."""
    b, email, old = person("forgetful")
    f = Browser()
    ask = lambda who: f.go(form_action(f.go(link_to(f.go(SITE + "/auth/login"), "Forgot password?")), "reset-credentials"), {"username": who})
    known, unknown = ask(email), ask(new_person("nobody"))
    said = "If this address has an account, we have sent an e-mail with a link."
    for page in (known, unknown):
        check(said in page.text(), f"after asking: {page.brief()}")
    m = newest_mail(email, 2)
    check(m["Subject"] == "Choose a new password", f"the e-mail is called {m['Subject']!r}")
    check("1 hour" in m["Text"], "the e-mail does not say how long its link works")
    fresh = Browser()
    page = fresh.go(mail_link(m))
    look(page, "Choose your password", "at least 10 characters")
    page = choose_password(fresh, page, "short")
    check("Use at least 10 characters." in page.text(), "a short new password is accepted")
    new = new_password()
    look(choose_password(fresh, page, new), "Your password is saved")
    check("Wrong e-mail address or password." in sign_in(Browser(), email, old).text(), "the old password still works")
    check(sign_in(Browser(), email, new).url == SITE + "/", "the new password does not work")
    page = fresh.go(mail_link(m))
    check(form_action(page, "required-action") is None and "no longer valid" in page.text() or "Start again" in page.text(), f"the link works twice: {page.brief()}")
    limit = time.monotonic() + int(os.environ.get("ONLINE_SESSION_SECONDS", "330"))
    while b.session():
        check(time.monotonic() < limit, "the old session is still signed in")
        time.sleep(5)
    print("new password by e-mail; the old password, the old session and the used link no longer work; an unknown address gets the same answer")


def half_way():
    """Address confirmed, but the page closed before a password was chosen: the link says what to do, and it works."""
    b, email = Browser(), new_person("halfway")
    register(b, email)
    link = mail_link(newest_mail(email, 1))
    look(b.go(link), "Choose your password")
    page = Browser().go(link)
    check("already confirmed" in page.text() and "Forgot password?" in page.text(), f"opened again: {page.brief()}")
    b = Browser()
    b.go(form_action(b.go(link_to(b.go(SITE + "/auth/login"), "Forgot password?")), "reset-credentials"), {"username": email})
    password = new_password()
    page = choose_password(b, b.go(mail_link(newest_mail(email, 2))), password)
    check(page.url == SITE + "/" and b.session(), f"in the browser that asked, the person is not signed in: {page.brief()}")
    check(sign_in(Browser(), email, password).url == SITE + "/", "the password chosen later does not work")
    print("confirmed without a password: the page says what to do, and Forgot password lets the person in")


def trap():
    """A program that fills in every field of the form gets no account and no e-mail."""
    email = new_person("robot")
    page = register(Browser(), email, website="http://spam.example.test")
    check(form_action(page, "registration") and "Leave this field empty" in html.unescape(page.body), f"the form was accepted: {page.brief()}")
    check('class="pf-c-form-control"' in page.body and 'id="website"' in page.body, "the hidden field is missing")
    time.sleep(3)
    check(not mails(email), "an e-mail was sent")
    print("a filled-in hidden field: no account, no e-mail")


def refused():
    """A sign-in that cannot be finished returns to the site with a reason, never to a bare error."""
    b = Browser()
    for query, reason in (("code=x&state=y", "expired"), ("error=access_denied&state=x", "expired"), ("", "expired")):
        r = b.once("GET", SITE + "/auth/callback?" + query)
        check(r.status == 303 and r.headers["Location"] == "/?signin=" + reason, f"/auth/callback?{query}: {r.status} {r.headers.get('Location')} {r.body[:100]}")
    b.go(SITE + "/auth/login")
    r = b.once("GET", SITE + "/auth/callback?error=temporarily_unavailable&state=x")
    check(r.status == 303 and r.headers["Location"] == "/?signin=failed", f"a refused sign-in: {r.status} {r.headers.get('Location')}")
    print("an expired or refused sign-in returns to the site with its reason")


def stopped(page, title, *texts, longest=3600):
    """The page for too many attempts: the site's look, how long to wait, a way back."""
    look(page, title, *texts, status=429)
    check(0 < int(page.headers.get("Retry-After") or 0) <= longest, f"Retry-After: {page.headers.get('Retry-After')}")
    check(re.search(r"Please try again in (about )?\d+ (minute|hour)s?\.", page.text()), f"it does not say for how long: {page.text()[:300]}")
    check(link_to(page, "Back to " + NAME) == SITE + "/", "no way back to the site")
    check("no-store" in page.headers.get("Cache-Control", ""), "the browser may keep the page")


def flood(what, most, attempt):
    """A program's attempts, several at the same time: exactly most of them must be let through. Returns one refusal."""
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        pages = list(pool.map(lambda _: attempt(), range(most + 4)))
    let_through = sum(p.status != 429 for p in pages)
    check(let_through == most, f"{what}: {let_through} let through, not {most}")
    return next(p for p in pages if p.status == 429)


def bot():
    """A program that keeps signing up is stopped, however it writes the address. Nobody else notices."""
    regular, email, password = person("regular")
    robot, tried = visitor(), []

    def sign_up():
        who = new_person("robot")
        page = register(Browser(robot), who)
        tried.append((page.status, who))
        return page
    stopped(flood("new accounts", 10, sign_up), "Too many attempts")
    b = Browser(robot)
    action = form_action(b.go(SITE + "/auth/register"), "registration")
    for other in ("/registration/?", "/registration;x=1?", "//registration?", "/./registration?", "/REGISTRATION?", "/%72egistration?", "/registration%2F?"):
        r = b.once("POST", action.replace("/registration?", other), form={"email": new_person("robot"), "firstName": "A", "lastName": "B"})
        check(r.status in (400, 404, 429), f"the form sent to …{other} is accepted: {r.status} {r.headers.get('Location')}")
    # somebody else, and people at the same address who do something else
    person("neighbour", visitor())
    check(sign_in(Browser(robot), email, password).url == SITE + "/", "a person at the robot's address cannot sign in")
    check(regular.session(), "a signed-in person was signed out")
    check([len(mails(who)) for status, who in tried if status == 200] == [1] * 10, "an accepted sign-up has no e-mail")
    check(not any(mails(who) for status, who in tried if status != 200), "a refused sign-up has an e-mail")
    print("one address: 10 new accounts an hour, then a clear page, in every spelling; others sign up and sign in as before")


def nagging():
    """A program that has e-mails sent again and again, to itself or to somebody else, is stopped."""
    _, email, _ = person("regular")
    robot = visitor()
    again = link_to(register(Browser(robot), new_person("robot")), "click here")
    stopped(flood("sending the e-mail again", 20, lambda: Browser(robot).once("GET", again)), "Too many attempts")
    b = Browser(robot)
    action = form_action(b.go(link_to(b.go(SITE + "/auth/login"), "Forgot password?")), "reset-credentials")
    stopped(flood("forgot password", 10, lambda: b.once("POST", action, form={"username": email})), "Too many attempts")
    b = Browser(visitor())
    page = b.go(form_action(b.go(link_to(b.go(SITE + "/auth/login"), "Forgot password?")), "reset-credentials"), {"username": email})
    check("we have sent an e-mail" in page.text(), f"at another address: {page.brief()}")
    print("one address: 20 e-mails sent again and 10 forgotten passwords an hour, then a clear page; others are not stopped")


def guesses():
    """A program that tries passwords is stopped; people at other addresses still sign in."""
    _, email, password = person("regular")
    robot = visitor()
    page = Browser(robot).go(SITE + "/auth/login")
    action = form_action(page, "authenticate")
    guess = lambda: Browser(robot).once("POST", action, form={"username": new_person("nobody"), "password": new_password(), "credentialId": ""})
    stopped(flood("passwords", 60, guess), "Too many attempts", longest=600)
    check(sign_in(Browser(visitor()), email, password).url == SITE + "/", "somebody else cannot sign in")
    print("one address: 60 passwords in 10 minutes, then a clear page; others sign in as before")


def crowd():
    """Many addresses at once: only as many e-mails as the mail account can send. Run it right after a start of Caddy."""
    most, longest = int(os.environ.get("ONLINE_MAILS", "100")), int(os.environ.get("ONLINE_MAILS_WAIT", "3600"))
    _, email, password = person("regular")
    sent, form = 1, SIGN_IN + "/realms/fddp/login-actions/"
    while sent < most:
        address = visitor()
        for n in range(min(10, most - sent)):
            r = Browser(address).once("POST", form + ("registration" if n % 2 else "reset-credentials"), form={})
            check(r.status != 429, f"stopped after {sent} e-mails, not after {most}")
            sent += 1
    page = register(Browser(visitor()), new_person("late"))
    stopped(page, "E-mail limit reached", "We cannot send any more e-mails for now.", longest=longest)
    check(sign_in(Browser(visitor()), email, password).url == SITE + "/", "signing in, which needs no e-mail, is stopped too")
    print(f"everyone together: {most} e-mails, then a clear page; signing in still works")


def codes():
    """Codes for alert addresses go to any address a person types: a program that asks for many is stopped."""
    ask = lambda who: Browser(who).once("POST", SITE + "/v1/notification-channels", body="{}", headers={"Content-Type": "application/json"})
    robot = visitor()
    r = flood("alert addresses", 30, lambda: ask(robot))
    check(r.json() == {"error": "too many attempts"} and 0 < int(r.headers["Retry-After"]) <= 3600, f"the refusal: {r.headers.items()} {r.body[:200]}")
    check(r.headers["Content-Type"].startswith("application/json"), r.headers["Content-Type"])
    check(ask(visitor()).status != 429, "another address is stopped too")
    print("one address: 30 requests for alert addresses an hour, then 429 for the site to explain")


def closed():
    """What an outsider must not reach: the sign-in service's inner pages, stored files, the parts' own addresses."""
    b, fddp = Browser(visitor()), SIGN_IN + "/realms/fddp/"
    gone = "This page does not exist"
    for url in ("/", "/admin/", "/admin/master/console/", "/admin/realms/fddp/users", "/realms/master", "/realms/master/protocol/openid-connect/auth?client_id=security-admin-console",
                "/realms/master/account/", "/metrics", "/health", "/health/ready", "/realms/fddp", "/realms/fddp/account/", "/realms/fddp/.well-known/openid-configuration",
                "/realms/fddp/protocol/openid-connect/certs", "/realms/fddp/clients-registrations/openid-connect", "//admin/", "/%61dmin/", "/realms/fddp/../master/account/"):
        look(b.once("GET", SIGN_IN + url), gone, status=404)
    for grant in ({"grant_type": "client_credentials", "client_id": "fddp-accounts", "client_secret": "x"}, {"grant_type": "password", "client_id": "admin-cli", "username": "admin", "password": "x"}):
        look(b.once("POST", fddp + "protocol/openid-connect/token", form=grant), gone, status=404)

    for path in ("/nothing-here", "/metrics", "/healthz", "/stats", "/config_dump", "/server_info", "/internal/accounts", "/check/v1/models", "/minio/", "/minio/health/live", "/minio/admin/v3/info",
                 "/fddp-raw-predictions/?list-type=2", "/fddp-batch-uploads/?list-type=2", "/fddp-exports/", "/fddp-audit/"):
        look(b.once("GET", SITE + path), gone, status=404)
    now = time.strftime("%Y%m%dT%H%M%SZ", time.gmtime())
    link = "?" + urllib.parse.urlencode({"X-Amz-Algorithm": "AWS4-HMAC-SHA256", "X-Amz-Credential": f"feature-drift/{now[:8]}/us-east-1/s3/aws4_request", "X-Amz-Date": now, "X-Amz-Expires": 900,
                                         "X-Amz-SignedHeaders": "content-length;host", "x-id": "PutObject", "X-Amz-Signature": secrets.token_hex(32)})
    tricks = {"X-Amz-Content-Sha256": "STREAMING-UNSIGNED-PAYLOAD-TRAILER", "X-Amz-Decoded-Content-Length": "3", "X-Amz-Trailer": "x-amz-checksum-crc32", "X-Amz-Meta-Snowball-Auto-Extract": "true"}
    for bucket in ("fddp-batch-uploads", "fddp-raw-predictions", "fddp-exports", "fddp-audit"):
        for query, headers in (("", {}), (link, {}), (link, tricks)):
            for method in ("PUT", "POST", "DELETE"):
                r = b.once(method, f"{SITE}/{bucket}/outsider.csv{query}", body="a,b", headers=headers)
                check(r.status in (403, 404, 405), f"{method} to {bucket} with {'a made-up link' if query else 'no link'}: {r.brief()}")

    for name in ("other.example.test", urllib.parse.urlsplit(MAIL).hostname):
        try:
            with ssl.create_default_context(cafile=CA).wrap_socket(socket.create_connection((SERVER, urllib.parse.urlsplit(SITE).port or 443), timeout=20), server_hostname=name):
                fail(f"it answers to the name {name}")
        except (ssl.SSLError, ConnectionError):
            pass
    r = b.once("GET", PLAIN + "/privacy")
    to = urllib.parse.urlsplit(r.headers.get("Location") or "")  # without the port, which is another one in a rehearsal
    check(r.status == 308 and (to.scheme, to.hostname, to.path) == ("https", urllib.parse.urlsplit(SITE).hostname, "/privacy"), f"without encryption: {r.status} {to.geturl()}")
    for url in (SITE + "/", SITE + "/v1/models", SITE + "/auth/login", SIGN_IN + "/admin/", b.once("GET", SITE + "/auth/login").headers["Location"]):
        r = b.once("GET", url)
        check(r.headers.get("Strict-Transport-Security") == "max-age=31536000", f"{url.split('?')[0]}: no Strict-Transport-Security")
        named = [f"{k}: {v}" for k, v in r.headers.items() if re.search(r"^(server|via|x-powered-by|x-envoy|x-amz|x-minio)|caddy|envoy|nginx|minio", f"{k}: {v}", re.I)]
        check(not named, f"{url.split('?')[0]} names the software behind it: {named}")
    print("closed: the sign-in service's inner pages, stored files, the parts' own addresses, other names; only https, and no answer names the software")


# ---- a company and its data ----
WINDOW = 300  # seconds: drift is calculated for every 5 minutes
LIMIT = 0.2  # for the change of a feature


def new_company(kind):
    """A person with a workspace, a model, a version and an API key."""
    b, email, password = person(kind)
    m = b.api("/v1/models", "POST", 201, {"name": f"{kind}-payments"})["id"]
    v = b.api(f"/v1/models/{m}/versions", "POST", 201, {
        "version_label": "v1", "feature_schema": {"amount": "number", "city": "string"}, "prediction_schema": {"is_fraud": "boolean"}})["id"]
    k = b.api("/v1/api-keys", "POST", 201, {"scopes": ["ingest"]})
    return b, {"email": email, "password": password, "tenant": b.session()["tenant_id"], "address": b.address,
               "model": m, "version": v, "key": secret(k["key"]), "key_id": k["id"]}


def back(who):
    """Signs a person in again, with the password of then."""
    b = Browser(who["address"])
    page = sign_in(b, who["email"], who["password"])
    check(page.url == SITE + "/" and b.session(), f"signing in again ended with {page.brief()}")
    return b


def row(amount):
    return {"amount": round(random.gauss(amount, 10), 2), "city": random.choice(("Delhi", "Goa", "Mumbai", "Pune"))}


def send(c, path, **body):
    """What a company's own program sends, with its key."""
    return Browser(c["address"]).once("POST", SITE + path, body=json.dumps(dict(body, model_id=c["model"], model_version_id=c["version"])),
                                      headers={"X-Api-Key": c["key"], "Content-Type": "application/json"})


def send_all(c, features, speed=40):
    """Sends predictions, by default a little below the limit of a key (50 a second). Returns their numbers and when each was accepted."""
    start = time.monotonic()

    def one(n, f):
        time.sleep(max(0.0, start + n / speed - time.monotonic()))
        r = send(c, "/v1/predictions", events=[{"features": f, "prediction": {"is_fraud": f["amount"] > 80}}])
        check(r.status == 202, f"a prediction: {r.status} {r.body[:200]}")
        return r.json()["event_id"], time.time()
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        return list(pool.map(one, range(len(features)), features))


def in_one_window(c, features):
    """Sends them all within the same 5 minutes. Returns when those began, and the numbers."""
    left = WINDOW - time.time() % WINDOW
    if left < 60:
        time.sleep(left + 1)
    began = int(time.time() // WINDOW * WINDOW)
    sent = send_all(c, features)
    check(time.time() < began + WINDOW, "sending took too long for one window")
    return began, sent


def version(c):
    return f"/v1/models/{c['model']}/versions/{c['version']}"


def result(b, c, feature, began, metric="psi"):
    """The drift result of the 5 minutes that began then, or None. PSI is for numbers only."""
    series = b.api(version(c) + "/drift?" + urllib.parse.urlencode({"window": "24h", "feature_name": feature, "metric_type": metric}))
    return next((p for s in series for p in s["points"] if datetime.fromisoformat(p["window_start"]).timestamp() == began), None)


def alert_mails(to):
    return [m for m in mails(to) if m["Subject"] in (f"{NAME}: Warning alert", f"{NAME}: Critical alert")]


def inside(part, *command):
    """What a command prints in one of the parts."""
    r = subprocess.run(["docker", "exec", f"feature-drift-{part}-1", *command], capture_output=True, text=True, timeout=120)
    check(r.returncode == 0, f"{part}: {command[0]}: {r.stderr[-500:]}")
    return r.stdout


# Runs in the repair worker, which can read what is stored.
STORED = """
import json, os, sys
from batch_worker.archive import ArchiveReader, s3_filesystem
e = os.environ
r = ArchiveReader(s3_filesystem(e["ARCHIVE_S3_ENDPOINT"], "us-east-1", e["ARCHIVE_S3_ACCESS_KEY_ID"], e["ARCHIVE_S3_SECRET_ACCESS_KEY"]), e["ARCHIVE_BUCKET"])
print(json.dumps([sorted(x[column] for x in r.read(sys.argv[1], r._files(f"{e['ARCHIVE_BUCKET']}/{root}tenant_id={sys.argv[1]}"), ["tenant_id", column]))
                  for root, column in (("", "event_id"), ("ground_truth/", "prediction_event_id"))]))
"""


def stored(tenant):
    """The numbers of the predictions, and of the predictions with a correct answer sent later, that are stored of a workspace."""
    return json.loads(inside("repair-worker", "python", "-c", STORED, tenant))


def files(tenant):
    """Every stored file of a workspace, with its checksum. One that is deleted at this moment is not there."""
    out = inside("minio", "sh", "-c", f"find /data -type f -path '*{tenant}*' ! -path '*/.minio.sys/*' -exec sha256sum {{}} + || true")
    return {path: digest for digest, path in (line.split(None, 1) for line in out.splitlines())}


def state(b, c):
    """Everything that the pages show of a company, and what is stored of it."""
    v = version(c)
    found = {p: b.api(p) for p in ("/v1/tenant", "/v1/models", f"/v1/models/{c['model']}/versions", v + "/alert-rules", f"{v}/baselines/{c['baseline']}", v + "/drift?window=24h",
                                   f"/v1/alerts?model_id={c['model']}", "/v1/notification-channels", "/v1/api-keys", "/v1/users", "/v1/training-setting", f"/v1/predictions/batch-upload/{c['job']}")}
    found["counted predictions"] = b.api("/v1/usage")["predictions_ingested"]
    found["stored predictions and answers"] = stored(c["tenant"])
    found["stored files"] = files(c["tenant"])
    check(len(found["stored files"]) > 2, f"the stored files: {found['stored files']}")
    found["activity"] = [x["id"] for x in b.api("/v1/audit-log?page_size=200")]
    return found


def difference(was, now):
    """Only what is different of two values, so that a message can show it."""
    if isinstance(was, dict) and isinstance(now, dict):
        return {k: difference(was.get(k), now.get(k)) for k in {**was, **now} if was.get(k) != now.get(k)}
    if isinstance(was, list) and isinstance(now, list):
        if len(was) == len(now):
            return [difference(a, b) for a, b in zip(was, now) if a != b]
        return {"gone": [x for x in was if x not in now], "new": [x for x in now if x not in was]}
    return f"{was} became {now}"


def same(b, c):
    """Nothing of a company has changed since `note`."""
    was, now = remember("state"), state(b, c)
    lost = set(was.pop("activity")) - set(now.pop("activity"))
    check(not lost, f"{len(lost)} entries of the activity log are lost")
    for what in was:
        check(now[what] == was[what], f"{what} is not as it was: {json.dumps(difference(was[what], now[what]))[:1400]}")
    check(len(alert_mails(c["alerts_to"])) == 1, f"the alert was e-mailed {len(alert_mails(c['alerts_to']))} times")
    return len(was) + 1


def site(*args, want=0):
    """The operator's command, as the README gives it: what it printed."""
    r = subprocess.run(["./site", *args], cwd=FOLDER, capture_output=True, text=True, timeout=900)
    check(r.returncode == want, f"./site {' '.join(args)} ended with {r.returncode}, want {want}: {(r.stdout + r.stderr)[-1500:]}")
    return r.stdout + r.stderr


def addresses():
    """The front door sees the visitor's own address, which its limits count by: Docker must not hide it."""
    me = visitor()
    with socket.create_connection((SERVER, urllib.parse.urlsplit(SITE).port or 443), timeout=20, source_address=(me, 0)):
        seen = inside("caddy", "cat", "/proc/net/tcp", "/proc/net/tcp6")
    check(re.search("(?i)" + ipaddress.ip_address(me).packed[::-1].hex() + r":[0-9a-f]{4} 01\b", seen), f"no connection from {me} is seen")
    print("the front door sees the visitor's own address")


# Runs in the repair worker: the same learning as for a company's repair, whose data must be from several days.
TRAINING = """
import random
import numpy as np, onnxruntime as ort
from batch_worker.concept_job import Target
from batch_worker.repair import DAY_NS, Example, repair
rng, rows = random.Random(1), []
for i in range(3000):
    amount, place = rng.uniform(0, 100), rng.choice(("north", "south"))
    rows.append(Example(at=i * 10 * DAY_NS // 3000, features={"amount": amount, "place": place}, truth=amount > (30 if place == "north" else 80), predicted=amount > 50))
out = repair(rows, {"amount": "number", "place": "string"}, Target("is_fraud", "binary"))
model = ort.InferenceSession(out.file, providers=["CPUExecutionProvider"])
for amount, place in ((60, "north"), (60, "south"), (10, "north"), (95, "south")):
    answer = dict(zip([o.name for o in model.get_outputs()], model.run(None, {"amount": np.array([[amount]], np.float32), "place": np.array([[place]], object)})))["answer"]
    print(int(np.ravel(answer)[0]), end="")
"""


def training():
    """A model is trained, compared and written to a file on this kind of processor, and the file answers right."""
    got = inside("repair-worker", "python", "-c", TRAINING).split()
    check(got[-1:] == ["1001"], f"the new model answers {got}")
    print("a new model is trained, better than the old one, and its file answers right")


def company():
    """A company's first hour: a model, its normal data from a file, its own program, a chart, a limit, an alert by e-mail, a colleague."""
    b, c = new_company("company")
    v, upload = version(c), "/v1/predictions/batch-upload"

    # The file with normal data, sent as the Models page does it: straight to the storage, with a signed link.
    good = [row(50) for _ in range(2000)]
    text = "features.amount,features.city,prediction.is_fraud\n" + "".join(f"{f['amount']},{f['city']},false\n" for f in good) + "a lot,Goa,false\n"
    link = b.api(upload + "/files", "POST", 201, {"format": "csv", "size_bytes": len(text)})
    check(link["upload_url"].startswith(SITE + "/fddp-batch-uploads/"), "the link for the file leads elsewhere")
    r = b.once("PUT", link["upload_url"], body=text.encode())
    check(r.status == 200, f"sending the file: {r.brief()}")
    check(b.once("PUT", link["upload_url"].replace("X-Amz-Signature=", "X-Amz-Signature=0"), body=text.encode()).status in (400, 403), "a changed link is accepted")
    c["job"] = b.api(upload, "POST", 202, {"model_id": c["model"], "model_version_id": c["version"], "pointer": link["pointer"]})["batch_job_id"]
    job = until(180, "the file is read", lambda: next((j for j in [b.api(f"{upload}/{c['job']}")] if j["status"] in ("completed", "failed")), None))
    check((job["status"], job["rows_accepted"], job["rows_rejected"]) == ("completed", 2000, 1), f"the file: {job}")
    mixed_until = (time.time() // WINDOW + 1) * WINDOW  # its rows count as arrived in these 5 minutes
    time.sleep(65)  # as the page: the storage worker writes once a minute
    for _ in range(6):
        c["baseline"] = b.api(v + "/baselines", "POST", 201, {"type": "static", "reference_pointer": job["archive_prefix"]})["id"]
        normal = until(180, "the normal data is described", lambda: next((x for x in [b.api(f"{v}/baselines/{c['baseline']}")] if x["stats_status"] != "pending"), None))
        counts = ((normal.get("computed_stats") or {}).get("features") or {}).get("city", {}).get("counts") or {}
        if sum(counts.values() if isinstance(counts, dict) else counts) == 2000:
            break
        time.sleep(30)
    else:
        fail(f"the normal data does not hold every row: {json.dumps(normal)[:600]}")

    # Where alerts go, and when there is one.
    channels, c["alerts_to"] = "/v1/notification-channels", new_person("alerts")
    channel = b.api(channels, "POST", 201, {"type": "email", "config": {"recipient": c["alerts_to"]}})["id"]
    b.api(f"{channels}/{channel}/verify", "POST", 202)
    m = newest_mail(c["alerts_to"], 1)
    code = re.search(r"code is: (\S+)", m["Text"])
    check(m["Subject"] == f"{NAME}: Confirmation code" and m["From"]["Address"] == MAIL_FROM and code, f"the e-mail with the code: {m['Subject']!r} from {m['From']}")
    b.api(f"{channels}/{channel}/verify", "POST", 200, {"code": code.group(1)})
    b.api(v + "/alert-rules", "POST", 201, {"feature_name": "amount", "metric_type": "psi", "threshold": LIMIT, "comparison": "gt", "suppression_window": "24h"})

    # A colleague signs up with the invited address and is in the same workspace.
    colleague = new_person("colleague")
    b.api("/v1/users/invite", "POST", 201, {"email": colleague, "role": "viewer"})
    b2, _, password = person("colleague", email=colleague)
    s = b2.session()
    check((s["tenant_id"], s["role"]) == (c["tenant"], "viewer"), f"the colleague is {s['role']} of {'this' if s['tenant_id'] == c['tenant'] else 'another'} workspace")
    c["colleague"] = {"email": colleague, "password": password, "address": b2.address}

    # Its own program sends: the amounts have changed, the cities have not.
    time.sleep(max(0.0, mixed_until - time.time()))
    began, sent = in_one_window(c, [row(90) for _ in range(400)])
    r = send(c, "/v1/ground-truth", event_id=sent[0][0], labels={"is_fraud": True})
    check(r.status == 202, f"a correct answer that is sent later: {r.status} {r.body[:200]}")
    changed = until(WINDOW + 240, "the drift result", lambda: result(b, c, "amount", began))
    calm = until(60, "the result of the other feature", lambda: result(b, c, "city", began, "js_divergence"))
    check(changed["sample_count"] == calm["sample_count"] == 400 and changed["value"] > LIMIT > 0.1 > calm["value"], f"the results: amount {changed}, city {calm}")
    alerts = until(120, "the alert", lambda: b.api(f"/v1/alerts?model_id={c['model']}")["alerts"])
    check([(a["feature_name"], a["status"]) for a in alerts] == [("amount", "new")], f"the alerts: {alerts}")
    until(180, "the alert's e-mail", lambda: alert_mails(c["alerts_to"]))
    m = newest_mail(c["alerts_to"], 2)
    text = m["Text"].replace("\r\n", "\n")
    check(text.startswith('company-payments, version v1: the input "amount" has changed.\n') and text.strip().endswith(f"See it under Alerts: {SITE}"), f"the alert's e-mail: {text}")
    until(180, "every prediction and the answer are stored", lambda: [len(x) for x in stored(c["tenant"])] == [2400, 1])
    until(60, "every prediction is counted", lambda: b.api("/v1/usage")["predictions_ingested"] == 2400)
    remember("company", c)
    print(f"a file of 2,000 rows sent and described; 400 predictions by program: drift {changed['value']:.2f} on amount and {calm['value']:.3f} on city; "
          "one alert with its e-mail; a colleague; the correct answer that was sent later is stored")


def note():
    """Writes down how everything of the company is, to compare it later."""
    c = remember("company")
    b = back(c)
    remember("jar", b.jar)
    s = remember("state", state(b, c))
    print(f"noted: {len(s)} things, among them {len(s['stored files'])} files, {s['counted predictions']} predictions and {len(s['activity'])} entries of the activity log")


def kept():
    """After an update, a stop or a restart of the server: the same password, and everything as it was."""
    c = remember("company")
    print(f"the same password works, and {same(back(c), c)} things are as they were")


# ---- the operator ----
def operator_signed_in():
    try:
        return back(remember("operator"))
    except FileNotFoundError:
        b, email, password = person("operator", email=OPERATOR)
        remember("operator", {"email": email, "password": password, "address": b.address})
        return b


def health(b):
    return b.api("/auth/operator/health")


def well():
    """The Health page: every program runs, there is a backup, and there is no warning."""
    b = operator_signed_in()
    check(b.session().get("operator") is True, "whoever signs up with OPERATOR_EMAIL is not the operator")

    def fine():
        try:
            h = health(b)
        except SystemExit:  # just started: not checked yet
            return None
        return h if h["programs"] and all(p["running"] for p in h["programs"]) and not h["warnings"] and h.get("last_backup") else None
    h = until(420, "everything is well on the Health page", fine)
    names = [p["name"] for p in h["programs"]]
    check(names == ["Drift calculation", "Prediction storage", "Limit check", "Alert routing", "Alert delivery", "Correct answer storage", "Usage count", "Activity log"], f"the programs: {names}")
    disk = shutil.disk_usage("/")
    check(abs(h["disk_percent"] - 100 * disk.used / (disk.used + disk.free)) < 3, f"the disk: {h['disk_percent']} %, and really {disk}")
    print(f"8 programs run, the disk is {h['disk_percent']} % full, the last backup was made at {h['last_backup']}, no warning")
    return b


def operator():
    """The Health page is for the operator only, and warns of a full disk and an old backup: on the page and by e-mail, and again when it is solved."""
    b = well()
    other, _, _ = person("other")
    got = other.once("GET", SITE + "/auth/operator/health").status, Browser().once("GET", SITE + "/auth/operator/health").status
    check(got == (403, 401), f"another person gets {got[0]}, a visitor {got[1]}")
    shown = lambda text: text in [w["text"] for w in health(b)["warnings"]]
    mailed = lambda text: sum(m["Subject"] == f"{NAME}: {text}" for m in mails(OPERATOR))
    late, full = "The last backup is more than a day old.", "The disk of the server is almost full."

    disk, filler = shutil.disk_usage("/"), "/var/lib/online-test-fills-the-disk"
    missing = int(0.87 * (disk.used + disk.free) - disk.used)
    check(missing > 0.08 * (disk.used + disk.free), f"the disk is too full already for this test: {disk}")
    began = time.monotonic()
    try:
        subprocess.run(["sudo", "fallocate", "-l", str(missing), filler], check=True, timeout=300)
        inside("backup", "sh", "-c", f"cp -p state/last-good state/kept && echo {int(time.time()) - 31 * 3600} > state/last-good")
        until(120, "the warning of an old backup", lambda: shown(late))
        until(120, "its e-mail", lambda: mailed(late) == 1)
        inside("backup", "mv", "state/kept", "state/last-good")
        until(120, "the end of that warning", lambda: not shown(late))
        until(120, "the e-mail that it is solved", lambda: mailed("Solved: " + late) == 1)
        until(780, "the warning of a full disk", lambda: shown(full))
        after = (time.monotonic() - began) / 60
        until(120, "its e-mail", lambda: mailed(full) == 1)
    finally:
        subprocess.run(["sudo", "rm", "-f", filler], check=True, timeout=300)
    until(120, "the end of that warning", lambda: not shown(full))
    until(120, "the e-mail that it is solved", lambda: mailed("Solved: " + full) == 1)
    check(mailed(late) == mailed(full) == 1, "a warning was e-mailed twice")
    print(f"another person gets 403 and a visitor 401; both warnings came and went, each with one e-mail; that of the disk after {after:.0f} minutes")


def test_mail():
    """The test e-mail that `./site test-mail` has sent."""
    m = newest_mail(OPERATOR, 1)
    check(m["Subject"] == f"{NAME}: test e-mail" and m["From"]["Address"] == MAIL_FROM and m["From"]["Name"] == NAME, f"{m['Subject']!r} from {m['From']}")
    print("the test e-mail has arrived")


def cleaning():
    """What is deleted by itself: a stored file after 90 days, and an account that nobody has confirmed (here after a minute, not after 7 days)."""
    c, path = remember("company"), f"date={datetime.now(timezone.utc) - timedelta(days=100):%Y-%m-%d}/old.parquet"
    before = files(c["tenant"])
    inside("repair-worker", "python", "-c", """
import os, sys
from batch_worker.archive import s3_filesystem
e = os.environ
with s3_filesystem(e["ARCHIVE_S3_ENDPOINT"], "us-east-1", e["ARCHIVE_S3_ACCESS_KEY_ID"], e["ARCHIVE_S3_SECRET_ACCESS_KEY"]).open_output_stream(f"{e['ARCHIVE_BUCKET']}/tenant_id={sys.argv[1]}/{sys.argv[2]}") as f:
    f.write(b"old")
""", c["tenant"], path)
    check(len(files(c["tenant"])) > len(before), "the old file is not there")  # one or two: the storage keeps what was sent in parts beside its description
    accounts = lambda email: int(inside("postgres", "psql", "-U", "fddp_owner", "-d", "keycloak", "-XtAc", f"SELECT count(*) FROM user_entity WHERE email = '{email}'"))
    never = new_person("never")
    register(Browser(), never)
    newest_mail(never, 1)
    check(accounts(never) == 1, "there is no account to delete")
    time.sleep(62)
    for part in ("archival-worker", "rbac-service"):  # both look at their start, and then every day or hour
        subprocess.run(["docker", "restart", f"feature-drift-{part}-1"], check=True, capture_output=True, timeout=120)
    until(120, "the old file is deleted", lambda: files(c["tenant"]) == before)
    until(120, "the account is deleted", lambda: accounts(never) == 0)
    check(accounts(c["email"]) == 1, "a confirmed account is deleted, too")
    print(f"a file of 100 days ago and an account that nobody confirmed are gone; {len(before)} newer files and the confirmed accounts are there")


def holds(tenant):
    """How much there is of a workspace: rows in every table that says whose a row is, and stored files."""
    found = {}
    for part, db in (("postgres", "fddp"), ("timescaledb", "fddp_metrics")):
        psql = [part, "psql", "-U", "fddp_owner", "-d", db, "-XtAc"]
        tables = inside(*psql, "SELECT relname FROM pg_class c JOIN pg_attribute a ON a.attrelid = c.oid WHERE a.attname = 'tenant_id' "
                               "AND NOT a.attisdropped AND c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')").split()
        found.update(x.split("=") for x in inside(*psql, " UNION ALL ".join(f"SELECT '{t}=' || count(*) FROM {t} WHERE tenant_id::text = '{tenant}'" for t in tables)).split())
    return dict({t: int(n) for t, n in found.items()}, files=len(files(tenant)))


def delete_workspace():
    """The operator deletes the company with everything in it. Another workspace does not change."""
    c, b2 = remember("company"), operator_signed_in()
    b, other = back(c), b2.session()["tenant_id"]
    had, others = holds(c["tenant"]), holds(other)
    empty = [t for t in ("models", "model_versions", "alert_rules", "alerts", "api_keys", "users", "notification_channels", "drift_metrics", "files") if not had[t]]
    check(not empty, f"before: {had}")
    check(c["tenant"] in site("workspace", "check", c["email"]), "`check` does not find the workspace by the person's address")
    said = site("workspace", "delete", c["tenant"])
    check("Nothing was deleted" in said and b.session(), f"without yes: {said[-800:]}")
    said = site("workspace", "delete", c["tenant"], "yes")
    check("The workspace is deleted. Nothing of it was found afterwards." in said, f"the command said: {said[-800:]}")
    left = {k: n for k, n in holds(c["tenant"]).items() if n}
    check(not left, f"left of the workspace: {left}")
    got = b.once("GET", SITE + "/v1/tenant").status, send(c, "/v1/predictions", events=[{"features": row(50), "prediction": {"is_fraud": False}}]).status
    check(got == (401, 401), f"its person, who was signed in, and its key get {got}")
    for who in (c, c["colleague"]):
        check("Wrong e-mail address or password." in sign_in(Browser(), who["email"], who["password"]).text(), "a deleted account can still sign in")
    now = holds(other)
    changed = {k: (n, now[k]) for k, n in others.items() if now[k] < n}
    check(not changed and b2.api("/v1/tenant")["id"] == other, f"another workspace has changed: {changed}")
    print(f"a workspace with {had['files']} files and rows in {sum(1 for k, n in had.items() if n and k != 'files')} tables is deleted: nothing of it is left, "
          "its people and its key are refused, and another workspace is as it was")


# ---- a backup and its return ----
def busy():
    """Another company sends all the time, also while the backup is made, until the file `enough` is there."""
    _, c = new_company("busy")
    c["sent"] = send_all(c, [row(50) for _ in range(10)], speed=5)
    remember("busy", c)
    while not os.path.exists(os.path.join(WORK, "enough")):
        c["sent"] += send_all(c, [row(50) for _ in range(10)], speed=5)
    remember("busy", c)
    print(f"{len(c['sent'])} predictions sent and accepted")


def later():
    """What is changed after the backup, and what a restore therefore undoes."""
    c = remember("company")
    b = back(c)
    b.api("/v1/models", "POST", 201, {"name": "made-after-the-backup"})
    b.api(f"/v1/api-keys/{c['key_id']}", "DELETE", 204)
    _, email, password = person("later")
    remember("later", {"email": email, "password": password})
    print("after the backup: a new model, a deleted key and a new person")


def restored():
    """After a restore everything is as it was when the backup was made: pages, files, accounts, passwords. What came later is gone."""
    c, busy_one, before = remember("company"), remember("busy"), Browser()
    before.jar = remember("jar")
    check(before.session() is None, "somebody is still signed in from before")
    things = same(back(c), c)
    s = back(c["colleague"]).session()
    check((s["tenant_id"], s["role"]) == (c["tenant"], "viewer"), f"the colleague: {s}")
    late = remember("later")
    check("Wrong e-mail address or password." in sign_in(Browser(), late["email"], late["password"]).text(), "a person who came after the backup still has an account")

    # The company that kept sending: nothing is there twice, and nothing older than a minute and a half is missing.
    made, sent = float(open(os.path.join(WORK, "backup.started"), encoding="utf-8").read()), dict(busy_one["sent"])
    there = stored(busy_one["tenant"])[0]
    lost = [n for n, t in sent.items() if t < made - 90 and n not in set(there)]
    check(len(there) == len(set(there)) and set(there) <= set(sent), f"stored of the busy company: {len(there)} predictions, {len(set(there))} different ones, {len(set(there) - set(sent))} unknown ones")
    check(not lost, f"{len(lost)} of the {len(sent)} predictions of the busy company are lost")
    remember("busy", dict(busy_one, sent=[(n, t) for n, t in sent.items() if n in set(there)]))
    print(f"{things} things are as they were, old passwords work, everybody has to sign in again, and what came later is gone; "
          f"of the company that kept sending, {len(there)} of {len(sent)} predictions are there, each once, and none older than 90 seconds is missing")


def new_data():
    """After a restore new predictions are counted once and stored beside the old ones, also with a key that was deleted after the backup."""
    for name, amount, n in (("busy", 50, 40), ("company", 90, 400)):
        c = remember(name)
        b = back(c)
        counted, there = b.api("/v1/usage")["predictions_ingested"], stored(c["tenant"])[0]
        began, sent = in_one_window(c, [row(amount) for _ in range(n)])
        now = lambda: b.api("/v1/usage")["predictions_ingested"] - counted
        until(120, f"{n} new predictions of {name} are counted", lambda: now() >= n)
        until(180, f"{n} new predictions of {name} are stored", lambda: len(stored(c["tenant"])[0]) >= len(there) + n)
        check(now() == n, f"{name}: {now()} predictions counted, not {n}")
        check(sorted(there + [i for i, _ in sent]) == stored(c["tenant"])[0], f"{name}: what is stored is not what was there and what was sent")
        if name == "busy":
            remember(name, dict(c, sent=c["sent"] + sent))
        else:
            remember("window", began)
    print("after the restore, 440 new predictions of two companies are counted once and stored beside the old ones")


def new_result():
    """The drift calculation goes on after a restore, with the normal data that was brought back."""
    c, began = remember("company"), remember("window")
    b = back(c)
    p = until(WINDOW + 240, "the drift result of the new predictions", lambda: result(b, c, "amount", began))
    check(p["sample_count"] == 400 and p["value"] > LIMIT, f"the result: {p}")
    until(120, "the alert is brought up to date", lambda: datetime.fromisoformat(b.api(f"/v1/alerts?model_id={c['model']}")["alerts"][0]["last_window_start"]).timestamp() == began)
    print(f"400 new predictions, drift {p['value']:.2f}")


CHECKS = {f.__name__.replace("_", "-"): f for f in (pages, signup, other_browser, half_way, forgot, trap, refused, bot, nagging, guesses, crowd, codes, closed,
                                                        addresses, training, company, note, kept, well, operator, test_mail, cleaning, delete_workspace,
                                                        busy, later, restored, new_data, new_result)}

if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in CHECKS:
        sys.exit("usage: online_e2e.py " + " | ".join(CHECKS))
    CHECKS[sys.argv[1]]()
