#!/usr/bin/env python3
"""Exercise real ViaTest form submission and session cookies using synthetic loopback accounts."""
import html
import json
import re
import secrets
import sys
import time
from contextlib import contextmanager
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Queue
from threading import Thread
from urllib.parse import parse_qs, quote

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, REPO, workspace

ASK = "password save asked 127.0.0.1"
checks = []


def check(label, ok):
    if not ok:
        raise AssertionError(label)
    print("PASS", label, flush=True)
    checks.append(label)


class Fixture(BaseHTTPRequestHandler):
    """All accounts expire when this single test stops. Only the server sees the session cookie."""
    def log_message(self, *args):
        pass

    def reply(self, status, body="", cookie=None, plain=False):
        data = (body if plain else "<!doctype html><meta charset=utf-8><title>Via QA</title>" + body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "text/plain" if plain else "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", "default-src 'none'; form-action 'self'; connect-src 'self'")
        if cookie is not None:
            age = 600 if cookie else 0
            self.send_header("Set-Cookie", f"qa={cookie}; Max-Age={age}; Path={self.server.path}; Secure; HttpOnly; SameSite=Strict")
        self.end_headers()
        self.wfile.write(data)

    def route(self):
        host = self.server.origin.removeprefix("http://")
        if self.headers.get("Host") != host or not self.path.startswith(self.server.path):
            return ""
        return self.path[len(self.server.path):].split("?", 1)[0]

    def user(self):
        item = SimpleCookie(self.headers.get("Cookie", "")).get("qa")
        return self.server.sessions.get(item.value) if item else None

    def do_GET(self):
        route = self.route()
        if route == "me":
            user = self.user()
            return self.reply(200 if user else 401, user or "", plain=True)
        if route == "start":
            return self.reply(200, "<p>Session check</p>")
        if route == "identify":
            return self.reply(200, """<form id=form method=post>
            <input id=user name=user autocomplete=username><button>Continue</button></form>""")
        if route == "login":
            query = parse_qs(self.path.partition("?")[2])
            name = self.server.names.get(query.get("hint", [""])[0], "")
            return self.reply(200, self.form(name))
        self.reply(404)

    def form(self, name="", hidden=False):
        kind = "hidden" if hidden else "text"
        return f"""<form id=form action="{self.server.path}login" method=post>
        <input id=user name=user type="{kind}" autocomplete=username value="{html.escape(name)}">
        <input id=password name=password type=password autocomplete=current-password>
        <button>Sign in</button></form>"""

    def do_POST(self):
        route = self.route()
        if not route or self.headers.get("Origin") != self.server.origin:
            return self.reply(403)
        if route in ("identify", "login"):
            length = int(self.headers.get("Content-Length", 0))
            if not 0 < length <= 512:
                return self.reply(400)
            fields = parse_qs(self.rfile.read(length).decode("ascii"), max_num_fields=2)
            user = fields.get("user", [""])[0]
            secret = self.server.accounts.get(user)
            if route == "identify":
                return self.reply(401) if secret is None else self.reply(200, self.form(user, hidden=True))
            if secret is None or fields.get("password") != [secret]:
                retired = fields.get("password") == [self.server.retired.get(user)]
                self.server.results.put((user, "retired" if retired else "invalid"))
                return self.reply(401, self.form())
            token = secrets.token_urlsafe()
            self.server.sessions[token] = user
            self.server.results.put((user, "accepted"))
            return self.reply(200, "<p>Signed in</p>", cookie=token)

        user = self.user()
        if not user or route not in ("logout", "rotate", "close"):
            return self.reply(403)
        if route in ("rotate", "close"):
            self.server.retired[user] = self.server.accounts[user]
        if route == "rotate":
            self.server.accounts[user] = secrets.token_urlsafe(20)
        if route == "close":
            del self.server.accounts[user]
        self.server.sessions = {k: v for k, v in self.server.sessions.items() if v != user}
        self.reply(200, cookie="")


@contextmanager
def site():
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        server.origin = "http://127.0.0.1:" + str(server.server_port)
        server.path = "/" + secrets.token_hex(12) + "/"
        server.url = server.origin + server.path
        server.names = {k: "fixture-" + secrets.token_hex(5) for k in ("a", "b")}
        server.accounts = {name: secrets.token_urlsafe(20) for name in server.names.values()}
        server.retired = {}
        server.sessions = {}
        server.results = Queue()
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            yield server
        finally:
            server.shutdown()


def evaluate(app, expression):
    answer = app.cdp("Runtime.evaluate", expression=expression, awaitPromise=True,
                     returnByValue=True, userGesture=True)
    event = json.loads(answer.split("→", 1)[1])
    if "exceptionDetails" in event or event["result"]["type"] != "boolean":
        raise RuntimeError("Unexpected fixture response")
    return event["result"]["value"]


def state(app, http, label, who=None):
    expected = "r.status === 401" if not who else f"r.status === 200 && await r.text() === {json.dumps(http.names[who])}"
    ok = evaluate(app, f"fetch('me').then(async r => {expected})")
    check(label, ok)


def visit(app, http, space, label, *, hint="", filled=False, private=False):
    url = http.url + "login?case=" + label + "&hint=" + hint
    app.page(url, space, private)
    time.sleep(1.25)
    ready = evaluate(app, f"location.href === {json.dumps(url)} && !!document.getElementById('form')")
    check(label + ".form", ready)
    if filled:
        check(label + ".autofilled", evaluate(app, "password.matches(':-webkit-autofill')"))
    else:
        check(label + ".empty", evaluate(app, "user.value === '' && password.value === '' && !password.matches(':-webkit-autofill')"))


def type_field(app, field, value):
    if not evaluate(app, f"({field}.focus(), {field}.select(), document.activeElement === {field})"):
        raise RuntimeError("Expected fixture input")
    app.cdp("Input.insertText", text=value)
    time.sleep(.25)


def submit(app, http, label, who, *, type_in=False, valid=True):
    if type_in:
        name = http.names[who]
        type_field(app, "user", name)
        type_field(app, "password", http.accounts[name])
    start = len(app.log())
    app.cdp("Runtime.evaluate", expression="form.requestSubmit()", userGesture=True)
    result = http.results.get(timeout=8)
    check(label + ".server", result == (http.names[who], "accepted" if valid else "retired"))
    app.wait("HTTP 200" if valid else "HTTP 401", start)
    time.sleep(.8)
    return start


def answer_save(app, start, button="Save", choice="save"):
    app.wait(ASK, start)
    app.debug("password save 127.0.0.1 answered " + choice, answerDialog=button)
    time.sleep(.7)


def save(app, http, label, who):
    answer_save(app, submit(app, http, label, who, type_in=True))


def no_prompt(app, start, label):
    current = app.debug("password save current:", passwordSave="current")
    check(label + ".no_save", "current: none" in current and ASK not in app.log()[start:])


def revoke(app, http, label, action="logout", who="a"):
    ok = evaluate(app, f"fetch('{action}', {{method:'POST'}}).then(r => r.ok)")
    check(label + ".revoked", ok and http.names[who] not in http.sessions.values())
    state(app, http, label + ".denied")


def sessions(root, http, first, second):
    with Browser(root) as app:
        visit(app, http, first, "normal")
        save(app, http, "normal", "a")
        state(app, http, "normal.authenticated", "a")
        check("normal.cookie_hidden", evaluate(app, "!document.cookie.includes('qa=')"))
        app.page(http.url + "start", second)
        state(app, http, "other.separate")
        visit(app, http, second, "other_login")
        save(app, http, "other_login", "b")
        state(app, http, "other.authenticated", "b")
        app.page(http.url + "start?return", first)
        state(app, http, "normal.return", "a")
        app.page(http.url + "start?incognito", private=True)
        state(app, http, "private.separate")
        app.send("action/closeWindow")
        time.sleep(.75)
        visit(app, http, first, "private", private=True)
        no_prompt(app, submit(app, http, "private", "b", type_in=True), "private")
        state(app, http, "private.authenticated", "b")
        app.send("action/closeWindow")
        time.sleep(.75)
        app.page(http.url + "start?again", private=True)
        state(app, http, "private.new_window")
        app.send("action/closeWindow")
    with Browser(root) as app:
        app.page(http.url + "start?restart", first)
        state(app, http, "normal.restart", "a")
        revoke(app, http, "normal_logout")
        app.page(http.url + "start?other", second)
        state(app, http, "other.unchanged", "b")
        revoke(app, http, "other_logout", who="b")
    with Browser(root) as app:
        app.page(http.url + "start?loggedout", first)
        state(app, http, "normal.logout_persists")
        visit(app, http, first, "saved", filled=True)
        submit(app, http, "saved", "a")
        state(app, http, "saved.reauthenticated", "a")


def change(root, http, first, second):
    with Browser(root) as app:
        visit(app, http, first, "original")
        save(app, http, "original", "a")
        revoke(app, http, "rotation", "rotate")
        visit(app, http, first, "old_password", filled=True)
        no_prompt(app, submit(app, http, "old_password", "a", valid=False), "old_password")
        state(app, http, "old_password.rejected")
        visit(app, http, first, "new_password", filled=True)
        submit(app, http, "new_password", "a", type_in=True)
        # The native update bubble can arrive after the form response under load.
        # Inspect each poll independently so two matching buttons can never pass.
        deadline = time.monotonic() + 6
        while True:
            start = len(app.log())
            app.debug("page dialogs update:", pageDialogs="update")
            rows = re.findall(r"page dialog update: .*?buttons=(.*?) fields=", app.log()[start:])
            buttons = [b for row in rows for b in row.split("|") if b in ("Update", "Update Password", "Update password")]
            if buttons or time.monotonic() >= deadline:
                break
            time.sleep(.2)
        check("new_password.prompt", len(buttons) == 1)
        app.debug("page dialogs confirm: pressed", pageDialogs="confirm", press=buttons[0])
        time.sleep(.8)
        revoke(app, http, "updated")
    with Browser(root) as app:
        visit(app, http, first, "updated_restart", filled=True)
        submit(app, http, "updated_restart", "a")
        revoke(app, http, "closed", "close")
        check("closed.server_removed", http.names["a"] not in http.accounts)
        visit(app, http, first, "stale", filled=True)
        no_prompt(app, submit(app, http, "stale", "a", valid=False), "stale")
        state(app, http, "closed.rejected")
        app.send("action/openPasswords")
        time.sleep(2)
        check("closed.manager", evaluate(app, "location.href === 'chrome://password-manager/passwords?q=127.0.0.1'"))


def multiple(root, http, first, second):
    with Browser(root) as app:
        for key in ("a", "b"):
            label = "save_" + key
            visit(app, http, first, label, filled=key == "b")
            save(app, http, label, key)
            revoke(app, http, label, who=key)
    with Browser(root) as app:
        for key in ("a", "b"):
            label = "choose_" + key
            visit(app, http, first, label, hint=key, filled=True)
            submit(app, http, label, key)
            state(app, http, label + ".authenticated", key)
            revoke(app, http, label, who=key)
        visit(app, http, second, "other")


def choices(root, http, first, second):
    with Browser(root) as app:
        visit(app, http, first, "decline")
        answer_save(app, submit(app, http, "decline", "a", type_in=True), "No", "notNow")
        revoke(app, http, "decline")
    with Browser(root) as app:
        visit(app, http, first, "decline_restart")
        answer_save(app, submit(app, http, "block", "a", type_in=True), "Never on this site", "never")
        revoke(app, http, "block")
    with Browser(root) as app:
        visit(app, http, first, "block_restart")
        no_prompt(app, submit(app, http, "blocked", "a", type_in=True), "blocked")
        revoke(app, http, "blocked")
        visit(app, http, second, "unaffected")
        save(app, http, "unaffected", "b")
    with Browser(root) as app:
        visit(app, http, second, "allowed_restart", filled=True)
        submit(app, http, "allowed_restart", "b")
        visit(app, http, first, "still_blocked")
        with site() as other:
            visit(app, other, second, "different_port")


def split_login(app, http, first, returning=False):
    label = "two_step_restart" if returning else "two_step"
    app.page(http.url + "identify", first)
    type_field(app, "user", http.names["a"])
    start = len(app.log())
    app.cdp("Runtime.evaluate", expression="form.requestSubmit()", userGesture=True)
    app.wait("HTTP 200", start)
    time.sleep(1.3)
    check(label + ".password_page", evaluate(app, "user.type === 'hidden' && password.type === 'password'"))
    if returning:
        check(label + ".autofilled", evaluate(app, "password.matches(':-webkit-autofill')"))
    else:
        type_field(app, "password", http.accounts[http.names["a"]])
    start = submit(app, http, label, "a")
    if not returning:
        answer_save(app, start)
    state(app, http, label + ".authenticated", "a")
    revoke(app, http, label)


def split_save(root, http, first, second):
    # Confirm storage independently of the password-only page's autofill policy.
    with Browser(root) as app:
        split_login(app, http, first)
    with Browser(root) as app:
        visit(app, http, second, "split_other")
        visit(app, http, first, "split_saved", hint="a", filled=True)
        submit(app, http, "split_saved", "a")
        state(app, http, "split_saved.authenticated", "a")


def two_step(root, http, first, second):
    for returning in (False, True):
        with Browser(root) as app:
            split_login(app, http, first, returning)


def switch_profile(root, http, first, second):
    def press(key, allowed=True):
        result = "pressed" if allowed else "not pressed"
        app.debug("sidebar address press " + key + ": " + result, sidebarAddressPress=key)

    with Browser(root) as app:
        visit(app, http, first, "owner")
        save(app, http, "owner", "a")
        press("viaProfile2")
        app.debug("current space linked: Home profile=Work", currentSpace="linked")
        state(app, http, "existing_tab_preserved", "a")
        visit(app, http, first, "fresh_profile")
        state(app, http, "fresh_profile.separate")
        save(app, http, "fresh_profile", "b")
        app.page(http.url + "start?other", second)
        state(app, http, "shared_profile", "b")
        press("viaSpace1")
        press("viaProfile1")
        app.debug("current space linked: Home profile=Default", currentSpace="linked")
        visit(app, http, first, "original_profile", filled=True)
        state(app, http, "original_profile.session", "a")
        app.send("action/newIncognitoWindow")
        time.sleep(1)
        press("viaProfile2", False)
        press("viaPortrait", False)


def retained_profile(root, http, first, second):
    """Edit and save on the already open page after changing its Space's default profile."""
    url = http.url + "start?retained"
    with Browser(root) as app:
        visit(app, http, first, "retained")
        app.debug("sidebar address press viaProfile2: pressed", sidebarAddressPress="viaProfile2")
        app.debug("current space linked: Home profile=Work", currentSpace="linked")
        save(app, http, "retained", "a")
        app.send("commandbar?mode=edit&query=" + quote(url, safe=""))
        time.sleep(.5)
        row = app.debug("command bar rows owner: open=1 mode=editURL", commandBarRows="owner")
        check("retained.edit", "selected=0 other:" + url in row)
        app.debug("loaded 127.0.0.1 (HTTP 200)", key="\r,36,0")
        state(app, http, "retained.edit_session", "a")
        visit(app, http, second, "retained.other")
        state(app, http, "retained.other_session")
        app.debug("sidebar address press viaSpace1: pressed", sidebarAddressPress="viaSpace1")
        app.debug("sidebar address press viaProfile1: pressed", sidebarAddressPress="viaProfile1")
        app.debug("current space reset: Home profile=Default", currentSpace="reset")
    history = json.loads((app.data / "history.json").read_bytes())
    rows = [row for row in history if row["url"] == url]
    check("retained.typed_owner", len(rows) == 1 and rows[0].get("profiles") == ["default"]
          and rows[0].get("typedCount", 0) > 0)
    with Browser(root) as app:
        visit(app, http, first, "retained.saved", filled=True)
        submit(app, http, "retained.saved", "a")
        visit(app, http, second, "retained.still_separate")


def run(test):
    with workspace() as root, site() as http:
        test(root, http, *Browser(root).seed_two_profiles())


if __name__ == "__main__":
    tests = {t.__name__: t for t in (sessions, change, multiple, choices, split_save, switch_profile)}
    chosen = sys.argv[1:] or list(tests)
    tests["retained_profile"] = retained_profile
    # Strict diagnostic: Chromium may require a user choice on password-only forms.
    tests["two_step"] = two_step
    if not set(chosen).issubset(tests):
        sys.exit("Choose " + ", ".join(tests))
    failed = False
    for name in chosen:
        try:
            run(tests[name])
        except Exception as error:
            import traceback
            print("FAIL", name, type(error).__name__, [f.lineno for f in traceback.extract_tb(error.__traceback__)])
            failed = True
    print(len(checks), "checks passed")
    sys.exit(int(failed))
