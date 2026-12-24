"""Exercise the signed ViaTest panel with a real local model and synthetic input."""
import sys
import time
from pathlib import Path
from urllib.parse import quote

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


def panel(app, action="status"):
    return app.debug("Via panel shown=", viaPanel=action).split("Via panel ", 1)[1].strip()


def wait_for(app, state, seconds=10):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        status = panel(app)
        if status == state:
            return
        if "state=failed" in status:
            raise RuntimeError("Local model unavailable or failed to generate an answer")
        time.sleep(.15)
    raise RuntimeError("Unexpected panel state: " + status)


def start(app):
    app.send("action/newTab")
    wait_for(app, "shown=1 state=idle answer=0")
    app.send("commandbar?query=" + quote("Answer with a single digit. What is three plus five?"))


with workspace() as root, Browser(root) as browser:
    browser.debug("Via options ai=device", viaOptions="device")
    start(browser)
    assert "state=generating" in panel(browser, "chat")
    browser.send("commandbar?query=editing")
    wait_for(browser, "shown=1 state=idle answer=0")
    browser.debug("command bar target edited: via.localChat editing ", commandBarTarget="edited")
    browser.send("action/newTab")
    wait_for(browser, "shown=0 state=idle answer=0")
    print("PASS edit cancels generation, keeps Chat local and the shortcut closes the panel")

    start(browser)
    browser.debug(commandBarMove=1)
    browser.debug(commandBarReturn="local")
    answered = "shown=1 state=ready answer=1"
    wait_for(browser, answered, 80)
    browser.debug(commandBarReturn="again")
    wait_for(browser, answered)
    print("PASS keyboard selection renders a local reply and Return keeps it open")
    browser.send("action/newTab")
    wait_for(browser, "shown=0 state=idle answer=0")

    start(browser)
    panel(browser, "chat")
    wait_for(browser, answered, 80)
    print("PASS direct Chat shortcut and fresh session")
    browser.send("action/newTab")
    wait_for(browser, "shown=0 state=idle answer=0")
