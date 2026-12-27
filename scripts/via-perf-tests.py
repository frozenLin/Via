#!/usr/bin/env python3
"""ViaTest rendering regression checks. Requires an awake Mac display and a signed test build."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import sys
from threading import Thread
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


PAGE = b"""<!doctype html><meta charset=utf-8><title>Performance fixture</title>
<style>main{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:14px}article{padding:12px}</style>
<main></main><script>
const grid = document.querySelector('main');
for (let i = 0; i < 420; i++) {
  const card = document.createElement('article');
  card.textContent = 'Card ' + i + '. Text that wraps when the available column width changes. '.repeat(3);
  grid.append(card);
}
let resizes = 0, frames = 0, hiddenAt = 0, hiddenMs = 0, hiddenFrames = 0;
addEventListener('resize', () => resizes++);
document.addEventListener('visibilitychange', () => {
  if (document.hidden) hiddenAt = performance.now();
  else hiddenMs = performance.now() - hiddenAt;
});
function tick(t) {
  if (!document.hidden) frames++;
  else if (t > hiddenAt + 100) hiddenFrames++;
  requestAnimationFrame(tick);
}
requestAnimationFrame(tick);
window.snapshot = () => ({w:innerWidth, h:innerHeight, resizes, frames, hiddenAt, hiddenMs, hiddenFrames});
</script>"""


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        pages = {"/grid": PAGE, "/other": b"<title>Second tab</title>"}
        if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}" or self.path not in pages:
            return self.send_error(404)
        data = pages[self.path]
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


def snapshot(app):
    result = app.cdp("Runtime.evaluate", expression="window.snapshot()", returnByValue=True)
    return json.loads(result.split("→", 1)[1])["result"]["value"]


def policy(app, command):
    event = app.debug("Via performance ", viaPerformance=command)
    state = re.search(r"mode=(\w+) effective=(\w+) panel=([01])", event)
    assert state, "Missing performance state"
    requested = "balanced" if command in ("read", "panel", "close") else command
    assert state[1] == requested and state[3] == str(int(command == "panel"))
    # A balanced preference may already be conserving energy on this Mac.
    assert state[2] == requested or (requested == "balanced" and state[2] == "saver")


def sidebar(app, command):
    expected = "live" if command == "performance" else "frozen"
    initial = before = snapshot(app)
    for opening in (False, True):
        try:
            event = app.send("action/toggleSidebar", "sidebar slide timing:")
        except TimeoutError:
            raise RuntimeError("Missing display-link frames. Check that the test display is connected and awake.") from None
        timing = re.search(r"sidebar slide timing: (\d+) frames, .* \((live|frozen)\)", event)
        assert timing and int(timing[1]) > 2 and timing[2] == expected, "Missing or incorrect slide animation"
        after = snapshot(app)
        changes = after["resizes"] - before["resizes"]
        assert (changes > 2 if expected == "live" else 1 <= changes <= 2), "Unexpected page resize count"
        if opening:
            assert (after["w"], after["h"]) == (initial["w"], initial["h"]), "Page did not return to its original size"
        else:
            assert after["w"] > initial["w"], "Closing the sidebar did not expand the page"
        before = after
    print("PASS", command, expected, "sidebar round trip, resize events", after["resizes"] - initial["resizes"])


def exercise(app, origin):
    policy(app, "read")
    app.page(origin + "/grid")
    sidebar(app, "default")
    app.send("action/toggleToolbar")
    time.sleep(.6)
    for mode in ("performance", "saver", "balanced"):
        policy(app, mode)
        sidebar(app, mode)
    before = snapshot(app)
    app.page(origin + "/other")
    time.sleep(1.5)
    app.send("action/previousTab")
    time.sleep(.5)
    after = snapshot(app)
    assert after["hiddenAt"] > before["hiddenAt"] and after["hiddenMs"] >= 1000
    assert after["hiddenFrames"] == before["hiddenFrames"], "Animation continued on the hidden tab"
    assert snapshot(app)["frames"] > after["frames"], "Animation failed to resume"
    policy(app, "panel")
    policy(app, "close")
    print("PASS hidden animation suspension, resume and resource panel")


if __name__ == "__main__":
    os.umask(0o077)
    with workspace() as root, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            with Browser(root, display_test=True) as app:
                exercise(app, f"http://127.0.0.1:{server.server_port}")
        finally:
            server.shutdown()
