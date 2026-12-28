"""Signed ViaTest integration. All documents and file grants live in the disposable workspace."""
import re
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


def state(app, **expected):
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        time.sleep(.15)
        line = app.debug("mia verification ", miaCheck=1)
        fields = dict(re.findall(r"(\w+)=(\w+)", line))
        if all(fields.get(k) == str(v) for k, v in dict(ready=1, full="true", **expected).items()):
            return fields
    raise AssertionError((expected, fields))


if __name__ == "__main__":
    with workspace() as root, Browser(root) as app:
        page = root / "interactive.html"
        markup = """<!doctype html><style>body{margin:0}section{height:2100px}</style>
        <a href="#view">Go</a><section></section><section id="view"><canvas></canvas></section>
        <script>document.body.append(document.createElement("button"));</script>"""
        page.write_text(markup + "<script>document.links[0].click()</script>")
        app.debug("mia preview html", miaOpen=str(page))
        first = state(app, links=1, buttons=1, canvas=1, hash=1)
        assert int(first["y"]) >= 2100
        app.send("action/goBack")
        state(app, hash=0, y=0)
        app.send("action/goForward")
        state(app, hash=1, y=first["y"])
        print("PASS full HTML tab, script-created button, anchor and native back/forward")

        start = len(app.log())
        app.debug(sleepTabs=0)
        time.sleep(.4)
        assert "html suspended" not in app.log()[start:]
        # A subsequent read must restore the scroll offset without relying on the file to jump.
        page.write_text(markup)
        other = root / "other.htm"
        other.write_text("<!doctype html><h1>Other</h1>")
        app.debug("mia preview html", miaOpen=str(other))
        state(app, links=0)
        app.debug("mia preview html suspended", sleepTabs=0)
        app.send("action/previousTab", "mia preview html")
        state(app, links=1, hash=0, y=first["y"], released="true", buttons=1)
        print("PASS visible tab protected, hidden WebView released and reading position restored")
