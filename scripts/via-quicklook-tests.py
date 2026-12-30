"""Regression checks for local previews in disposable, signed ViaTest profiles."""
import json
import re
import subprocess
import sys
import time
from pathlib import Path
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


def make_jpeg(path):
    swift = """
    import AppKit
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16,
        bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    memset(image.bitmapData!, 120, image.bytesPerPlane)
    FileHandle.standardOutput.write(image.representation(using: .jpeg, properties: [:])!)
    """
    path.write_bytes(subprocess.check_output(["/usr/bin/xcrun", "swift", "-e", swift]))


def selected(app, expected=None):
    marker = "selected tab check: "
    end = time.monotonic() + 6
    while time.monotonic() < end:
        value = app.debug(marker, selectedTab="check").split(marker)[-1].strip()
        if expected is None or value == expected:
            return value
        time.sleep(.1)
    raise AssertionError("Unexpected selected tab or window")


def grant(app, address):
    token = str(UUID(address.removeprefix("mia-preview://"))).upper()
    return json.loads((app.data / "LocalPreviews" / token).read_bytes())


def preview(app, file):
    app.debug("mia preview quicklook", miaOpen=str(file))
    app.debug("mia verification quicklook", miaCheck=1)
    return selected(app)


def verify_loads(app, count):
    # A profile mismatch used to tear down and recreate the same tab on every refresh.
    log = app.log()
    ids = re.findall(r"\btab ([A-F0-9]{8}) opens a page for ", log)
    assert len(ids) == len(set(ids)), "A tab reopened its page unexpectedly"
    assert log.count("mia preview loading") == count
    assert "mia preview unavailable" not in log


def check(root):
    jpeg, text = root / "sample.jpg", root / "sample.rtf"
    make_jpeg(jpeg)
    # A 2x2 lossless WebP with four synthetic RGB samples.
    webp = root / "sample.webp"
    webp.write_bytes(bytes.fromhex(
        "5249464638000000574542505650384c2c0000002f014000001f40906d1bda76"
        "b31364db86b69dec04d9b6a16d47fbfcc7ffdb6cb30dc8062853855944ff6307"))
    text.write_text(r"{\rtf1\ansi Test document}")
    browser = Browser(root)
    browser.seed_two_profiles()
    with browser as app:
        app.debug("current space check: Home profile=Default", currentSpace="check")
        home = preview(app, jpeg)
        assert grant(app, home).get("owner") is None
        app.send("action/space2")
        app.debug("current space check: Work profile=Work", currentSpace="check")
        work = preview(app, jpeg)
        assert work != home and grant(app, work)["owner"]
        time.sleep(1)
        selected(app, work)
    verify_loads(app, 2)
    print("PASS JPEG opened in two independent profiles")

    with Browser(root) as app:
        app.wait("mia preview quicklook", 0)
        selected(app, work)
        app.debug("mia verification quicklook", miaCheck=1)
        other = preview(app, text)
        assert grant(app, other)["owner"] == grant(app, work)["owner"]
        for action, target in [("previousTab", work), ("nextTab", other), ("closeTab", work)]:
            app.send("action/" + action)
            selected(app, target)
            app.debug("mia verification quicklook", miaCheck=1)
        cycles = [webp, jpeg] * 4
        for file in cycles:
            app.debug("mia preview quicklook", miaOpen=str(file))
            app.send("action/closeTab", "close tab: tab")
            selected(app, work)
        app.debug("mia verification quicklook", miaCheck=1)
        verify_loads(app, 2 + len(cycles))
        print("PASS restored Work preview, RTF, tab switches and eight rapid JPEG/WebP close cycles")

        grants = app.data / "LocalPreviews"
        before = set(grants.iterdir())
        app.send("action/newIncognitoWindow")
        selected(app, "none in an incognito window")
        private = preview(app, jpeg)
        assert private.endswith(" in an incognito window")
        assert set(grants.iterdir()) == before
        app.send("action/closeWindow")
        selected(app, work)
    verify_loads(app, 3 + len(cycles))
    assert private.split()[0] not in (browser.data / "sidebar.json").read_text()
    print("PASS incognito preview leaves no personal grant or saved tab")


if __name__ == "__main__":
    with workspace() as folder:
        check(folder)
