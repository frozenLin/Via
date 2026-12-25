"""Test the signed ViaTest only, with two synthetic profiles and a loopback page."""
import base64
import json
from pathlib import Path
import runpy
import sys
import time

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from via_login_probe import APP, Browser, REPO, workspace

fixtures = runpy.run_path(str(HERE / "via-login-tests.py"))


def press(app, action, enabled=True):
    status = "pressed" if enabled else "not pressed"
    app.debug(f"sidebar address press {action}: {status}", sidebarAddressPress=action)


def layout(app, expected):
    event = app.debug("sidebar address layout:", sidebarAddress="layout")
    assert expected in event


class SidebarBrowser(Browser):
    """In this one fixture the navigation row intentionally replaces the default toolbar."""
    expected_layout = "Via QA offscreen=1 appearance=0 layout=false palette=true home=true"


def profiles():
    with workspace() as root:
        browser = Browser(root)
        browser.seed_two_profiles()
        badge = browser.data / "ViaGoogle-Default.json"
        picture = (APP / "Contents/Resources/brand/via-mark-mono.png").read_bytes()
        badge.write_text(json.dumps(dict(label="Work", picture=base64.b64encode(picture).decode())))
        with browser as app:
            layout(app, "header=190 centres=141,167")
            press(app, "viaPortrait")
            press(app, "viaSpace2")
            time.sleep(.5)
            press(app, "viaPortrait", False)
            press(app, "viaUnbind", False)
            press(app, "viaSpace1")
            time.sleep(.5)
            press(app, "viaPortrait")
        settings = browser.data / "settings.json"
        prefs = json.loads(settings.read_bytes())
        prefs.update(toolbarDefaultMigrated=True, showToolbar=False)
        settings.write_text(json.dumps(prefs))
        with SidebarBrowser(root) as app:
            minimum = "222 centres=98,127,155,184"
            layout(app, "header=" + minimum)
            press(app, "viaPortrait")
            press(app, "viaUnbind")
            assert not badge.exists()
            press(app, "viaPortrait", False)
            for width, expected in [(250, "250 centres=107,141,175,209"), (261, "261 centres=118,152,186,220"), (190, minimum)]:
                app.debug(sidebarWidth=width)
                time.sleep(.4)
                layout(app, "header=" + expected)
        print("PASS profile isolation, restart, unbind, toolbar and sidebar layout")


def blank(self):
    self.send_response(200)
    self.send_header("Content-Type", "text/html; charset=utf-8")
    self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; img-src data:")
    self.end_headers()
    self.wfile.write(b'<!doctype html><body></body>')


def picker(root, http, first, second):
    src = (REPO / "Sources/Cra/UI/Sidebar/List/ViaProfilePortrait.swift").read_text()
    probe = src.split('let script = #"""', 1)[1].split('"""#', 1)[0].strip()
    # Only exercise the DOM predicate here. The host allowlist is tested in CraCore.
    setup = """(async () => {
        const slot = document.createElement('div');
        slot.id = 'gb';
        slot.setAttribute('role', 'button');
        slot.setAttribute('aria-label', 'Account (work@example.test)');
        document.body.replaceChildren(slot);
        const read = WANT_ACCOUNT => SCRIPT;
        if (read(true)) return false;
        const img = new Image();
        img.className = 'gbii';
        img.src = document.createElement('canvas').toDataURL();
        img.style = 'position:fixed;top:10px;right:10px;width:32px;height:32px';
        slot.append(img);
        await img.decode();
        const set = (i, s) => Object.defineProperty(i, 'currentSrc', {configurable:true,value:s});
        const trusted = 'https://lh3.googleusercontent.com/a/fixture';
        set(img, trusted);
        if (read(false)?.label !== '' || read(true)?.label !== 'work@example.test') return false;
        const before = read(true).key;
        set(img, trusted + '2');
        slot.setAttribute('aria-label', 'Other (other@example.test)');
        if (read(true).key === before || read(true).label !== 'other@example.test') return false;
        slot.setAttribute('aria-label', 'other@example.test work@example.test');
        if (read(true)) return false;
        slot.removeAttribute('aria-label');
        set(img, 'https://lh3.googleusercontent.com.invalid/a/fixture');
        if (read(true)) return false;
        set(img, trusted);
        img.style.top = '164px';
        if (read(true)) return false;
        img.style.top = '10px';
        const more = img.cloneNode();
        more.style.right = '70px';
        slot.append(more);
        await more.decode();
        set(more, trusted);
        if (read(true)) return false;
        more.remove();
        img.style.display = 'none';
        return read(true) === null;
    })()""".replace("SCRIPT", probe)
    with Browser(root) as app:
        app.page(http.url + "start", first)
        result = app.cdp("Runtime.evaluate", expression=setup, awaitPromise=True, returnByValue=True)
        assert json.loads(result.split("→", 1)[1])["result"].get("value") is True
        assert not list(app.data.glob("ViaGoogle-*.json"))
        print("PASS late image, label opt-in, account change, ambiguous, hidden and untrusted images")


if __name__ == "__main__":
    profiles()
    fixtures["Fixture"].do_GET = blank
    fixtures["run"](picker)
