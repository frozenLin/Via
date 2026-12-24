#!/bin/bash
# Local fixture only. The standalone app adapter uses an in-memory credential store.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/via-ai.XXXXXX")"
trap 'rm -rf "$work"' EXIT
ulimit -c 0
xcrun swiftc -swift-version 5 -parse-as-library ${CRA_TEST_SWIFTC_FLAGS:-} \
    Packages/CraCore/Sources/CraCore/{ViaChat,ViaTabTopics,ViaTidyModel,TidyTabs}.swift \
    Sources/Cra/Services/{TidyTabsModel,ViaAIProvider}.swift Tests/ViaAIProviderTests.swift -o "$work/test"
python3 -IB - "$work/test" <<'PY'
import json
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

calls = []


class Fixture(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, payload, redirect=False):
        data = json.dumps(payload).encode()
        self.send_response(status)
        if redirect:
            self.send_header("Location", "/forbidden")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Set-Cookie", "sample=do-not-resend")
        self.end_headers()
        try:
            self.wfile.write(data)
        except (ConnectionResetError, BrokenPipeError):
            pass

    def check(self):
        calls.append(self.path)
        assert self.headers.get("Authorization") == "Bearer fixture-only"
        assert self.headers.get("Cookie") is None

    def do_GET(self):
        self.check()
        ids = ["embedding"]
        if self.path == "/v1/models":
            ids.append("fixture-chat")
        self.send(200, {"data": [{"id": name} for name in ids]})

    def do_POST(self):
        self.check()
        query = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        messages = query["messages"]
        selected = self.path.startswith("/v1/")
        assert query["model"] == ("fixture-chat" if selected else "manual")
        text = messages[-1]["content"]
        route = self.path.split("/")[1]
        output = "Two"
        if route == "blocked":
            return self.send(401, {"error": "reflected fixture-only"})
        if route == "redirect":
            return self.send(307, {}, redirect=True)
        if route == "large":
            output = "x" * 70000
        elif route == "echo":
            output = self.headers["Authorization"]
        elif route == "malformed":
            return self.send(200, {})
        elif route == "slow":
            time.sleep(2)
        elif text == "Three":
            assert [m["content"] for m in messages[1:]] == ["One", "Two", "Three"]
            output = "Four"
        elif text != "One":
            assert len(messages) == 2
            assert json.loads(text) == [{"id": 0, "title": "ROS2"}, {"id": 1, "title": "Navigation"}]
            output = json.dumps({"groups": [{"name": "Robot", "tabs": [0, 1]}]})
        self.send(200, {"choices": [{"message": {"content": output}}]})


with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    subprocess.run([sys.argv[1], str(server.server_port)], check=True, timeout=35)
    server.shutdown()
assert calls == ["/v1/models", *(["/v1/chat/completions"] * 3), "/custom/v1/chat/completions",
                 *[f"/{name}/chat/completions" for name in ["blocked", "redirect", "large", "echo", "malformed"]],
                 "/no-model/models", "/slow/chat/completions"]
print("PASS exact requests on loopback, no automatic retries, redirects or cookies")
PY
