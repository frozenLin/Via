#!/usr/bin/env python3
"""Exercise sleep, wake, command panel and an interrupted session with local fixture pages only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import sys
from threading import Thread
import time

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


class Fixture(BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        self.wfile.write(b"<title>Session fixture</title>")

    def log_message(self, *args):
        pass


def state(root):
    document = json.loads((root / "data/sidebar.json").read_bytes())
    items = {item["id"]: item for item in document["items"]}
    return [(key, items[key]["data"]["tab"]["_0"]["savedURL"])
            for space in document["spaces"] for key in items[space["todayContainerID"]]["children"]]


def exercise(root, origin):
    started = time.monotonic()
    pages = [f"{origin}/page/{i}" for i in range(16)]
    app = Browser(root).__enter__()
    try:
        for page in pages:
            app.page(page)
        for index in range(60):
            app.send("action/nextTab")
            app.send("action/newTab")
            assert "visible=1" in app.debug("command panel shown opened:", commandPanelShown="opened")
            app.send("action/newTab")
            assert "visible=0" in app.debug("command panel shown closed:", commandPanelShown="closed")
            app.debug("the Mac sleeps", sleep=1)
            if index == 0:
                saved = state(root)
                assert sorted(url for _, url in saved) == sorted(pages)
            assert saved == state(root)
            app.debug("tab sleep: the Mac woke", wake=1)
            assert "tabs=16 " in app.debug("browser windows awake: kind=normal listed=1 tabs=", browserWindows="awake")
            time.sleep(1)
        # Kill this test process only, immediately after the sleep callback.
        app.page(origin + "/last")
        app.debug("the Mac sleeps", sleep=1)
        before = state(root)
        assert len(before) == 17 and set(saved) < set(before)
        app.process.kill()
        app.process.wait(timeout=15)
    finally:
        if app.process.poll() is None:
            app.stop()
    with Browser(root) as reopened:
        time.sleep(4)
        assert "tabs=17 " in reopened.debug("browser windows restored: kind=normal listed=1 tabs=", browserWindows="restored")
        assert before == state(root)
    assert before == state(root)
    print("PASS 60 simulated sleep/wake and panel cycles, interrupted save and 17 restored tabs in",
          round(time.monotonic() - started), "seconds")


if __name__ == "__main__":
    if not __debug__:
        sys.exit("Run without -O")
    with workspace() as root, ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        try:
            exercise(root, "http://127.0.0.1:" + str(server.server_port))
        finally:
            server.shutdown()
