#!/usr/bin/env python3
"""Exercise a synthetic Manifest V3 store copy in an isolated, signed ViaTest."""
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sys
from threading import Thread

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, REPO, workspace

FIXTURES = REPO / "Tests/Fixtures"
WORKER = """
chrome.runtime.onMessage.addListener((request, sender, reply) => {
  if (request !== 'check' || sender.id !== chrome.runtime.id) return;
  (async () => {
    const {seen} = await chrome.storage.local.get({seen: 0});
    await chrome.storage.local.set({seen: seen + 1});
    const self = await chrome.management.getSelf();
    reply(self.installType + ':' + seen);
  })();
  return true;
});
"""
SCRIPT = """
document.body.dataset.viaTest = 'started';
chrome.runtime.sendMessage('check').then(answer => document.body.dataset.viaTest = answer);
"""


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b"<!doctype html><body>Local extension fixture</body>")

    def log_message(self, *args):
        pass


def prepare(root):
    data = root / "data"
    spaces = Browser(root).seed_two_profiles()
    manifest = json.loads((FIXTURES / "StoreCopyExtension/manifest.json").read_bytes())
    digest = hashlib.sha256(base64.b64decode(manifest["key"])).hexdigest()
    extension = digest[:32].translate(str.maketrans("0123456789abcdef", "abcdefghijklmnop"))
    folder = data / "Extensions" / extension
    folder.mkdir(parents=True)
    runtime = {k: manifest[k] for k in ("manifest_version", "name", "version", "key", "update_url", "background")}
    runtime.update(permissions=["storage"], content_scripts=[dict(matches=["http://127.0.0.1/*"], js=["probe.js"])])
    (folder / "manifest.json").write_text(json.dumps(runtime))
    (folder / "worker.js").write_text(WORKER)
    (folder / "probe.js").write_text(SCRIPT)
    scopes = data / "extension-profiles.json"
    scopes.write_text(json.dumps({extension: ["Default"]}))
    return spaces, scopes


def check(app, origin, space, expected):
    app.page(origin + "/check", space)
    result = app.cdp("Runtime.evaluate", expression="""new Promise(resolve => {
      setTimeout(() => resolve(document.body.dataset.viaTest ?? 'absent'), 1500);
    })""", awaitPromise=True, returnByValue=True)
    value = json.loads(result.split("→", 1)[1])["result"].get("value")
    if value != expected:
        raise RuntimeError(f"Expected {expected}, received {value}")


def exercise(root, origin):
    (home, work), scopes = prepare(root)
    for run in range(2):
        with Browser(root) as app:
            check(app, origin, home, "normal:" + str(run))
            check(app, origin, work, "absent")
        print("PASS", "restart and storage" if run else "service worker and profile scope")
    scopes.write_text("malformed")
    with Browser(root) as app:
        check(app, origin, work, "absent")
        check(app, origin, home, "absent")
    print("PASS corrupt extension scope cannot enable a copy anywhere")


if __name__ == "__main__":
    os.umask(0o077)
    with workspace() as root, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            exercise(root, "http://127.0.0.1:" + str(server.server_port))
        finally:
            server.shutdown()
