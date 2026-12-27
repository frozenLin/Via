"""Exercise local account shortcuts with disposable ViaTest profiles and a loopback site."""
import base64
import json
from pathlib import Path
import runpy

profiles = runpy.run_path(str(Path(__file__).with_name("via-profile-tests.py")))
login = profiles["fixtures"]
Browser = login["Browser"]
press = profiles["press"]


def shortcuts(root, http, first, second):
    browser = Browser(root)
    data = browser.data
    work = json.loads((data / "sidebar.json").read_bytes())["profiles"][0]["id"]
    book = data / "ViaGoogle-Accounts.json"
    picture = (profiles["APP"] / "Contents/Resources/brand/via-mark-mono.png").read_bytes()
    # Duplicate labels ensure the selected owner and picture cannot be inferred from a name.
    label = "Synthetic account marker"
    for owner in ("Default", work):
        badge = dict(label=label)
        if owner == work:
            badge["picture"] = base64.b64encode(picture).decode()
        (data / f"ViaGoogle-{owner}.json").write_text(json.dumps(badge))

    def verify(stage, who, space=None):
        app.page(http.url + "start?case=" + stage, space)
        login["state"](app, http, stage, who)

    def bindings(home, other):
        assert book.stat().st_mode & 0o077 == 0
        contents = json.loads(book.read_bytes())
        rows = contents["entries"]
        assert len(rows) == 2 and rows[0]["id"] != rows[1]["id"]
        assert rows[0].get("owner") is None and rows[1]["owner"] == work
        assert base64.b64decode(rows[1]["identity"]["picture"]) == picture
        expected = {"Default": home, work: other}
        assert contents["primary"] == {key: rows[i]["id"] for key, i in expected.items() if i is not None}

    with browser as app:
        for space, who in [(first, "a"), (second, "b")]:
            login["visit"](app, http, space, "initial_" + who)
            login["save"](app, http, "initial_" + who, who)
            login["state"](app, http, "signed_in_" + who, who)
        verify("home", "a", first)
        press(app, "viaBoundPhoto", False)
        press(app, "viaPrimary2")
        press(app, "viaPortrait")
        press(app, "viaBoundPhoto")
        press(app, "viaPrimary2", False)
        bindings(1, 1)
        login["state"](app, http, "existing_tab", "a")
        verify("new_tab", "a")

    with Browser(root) as app:
        verify("home_restart", "a", first)
        bindings(1, 1)
        press(app, "viaBoundPhoto")
        # Refreshing an unchanged portrait must never rebuild the fallback person symbol.
        cost = app.debug("top bar cost avatar:", topBarCost="avatar", passes=100)
        assert "symbols=0" in cost.split()
        press(app, "viaBoundPhoto")
        # The test action follows the real profile route with about:blank as its destination.
        press(app, "viaOwner2")
        app.debug("current space owner: Work profile=Work", currentSpace="owner")
        verify("original_owner", "b")
        press(app, "viaPrimary1")
        press(app, "viaBoundPhoto", False)
        bindings(1, 0)
        verify("reverse_binding", "b")
        press(app, "viaSpace1")
        verify("returned", "a")
        press(app, "viaBoundPhoto")
        # Each shortcut still points to its original owner when both profiles reference each other.
        press(app, "viaOwner2")
        verify("original_owner_after_rebind", "b")
        press(app, "viaSpace1")
        verify("returned_again", "a")
        press(app, "viaUnbind")
        bindings(None, 0)
        press(app, "viaPortrait", False)
        verify("unbound", "a")
        press(app, "viaPrimary2")
        press(app, "viaSpace2")
        verify("owner_still_signed_in", "b")
        press(app, "viaPrimary2")
        bindings(1, 1)
        press(app, "viaForget2")
        press(app, "viaPortrait", False)
        verify("forgotten_owner", "b")

    with Browser(root) as app:
        verify("forgotten_home", "a", first)
        press(app, "viaPortrait", False)
        press(app, "viaOwner2", False)
        saved = json.loads(book.read_bytes())
        assert not saved["primary"] and len(saved["entries"]) == 1
        assert saved["entries"][0].get("owner") is None
        verify("forgotten_restart", "b", second)
        press(app, "viaPortrait", False)
        login["revoke"](app, http, "revoked", who="b")
        press(app, "viaPrimary1")
        login["state"](app, http, "shortcut_cannot_restore_session")
        verify("other_session_intact", "a", first)
        app.page(http.url + "start?private", private=True)
        login["state"](app, http, "private")
        for action in ("viaPrimary1", "viaOwner1", "viaForget1"):
            press(app, action, False)
        app.send("action/closeWindow")
    assert label not in (data / "sidebar.json").read_text()
    print("PASS account shortcuts, primary photo, original profile routing and session isolation")


if __name__ == "__main__":
    login["run"](shortcuts)
