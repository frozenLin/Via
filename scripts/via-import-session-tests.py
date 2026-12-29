"""Use only disposable ViaTest profiles and local fixtures. Never contact Google."""
import json
from pathlib import Path
import runpy
import time

fixture = runpy.run_path(str(Path(__file__).with_name("via-login-tests.py")))
Browser = fixture["Browser"]


class AfterImport(Browser):
    # Imported spaces no longer match the fresh install palette, but layout must be current.
    expected_layout = "Via QA offscreen=1 appearance=0 layout=true palette=false home=true"


def review(app, choice):
    app.debug("Via import session verified=true", viaImportSession=choice)


def seed_accounts(browser):
    profiles = json.loads((browser.data / "sidebar.json").read_bytes())["profiles"]
    for label, owner in [("Home", "Default"), ("Work", profiles[0]["id"])]:
        (browser.data / f"ViaGoogle-{owner}.json").write_text(json.dumps(dict(label=label)))


def check_profile_names(doc, spaces, expected):
    names = {p["id"]: p["name"] for p in doc["profiles"]}
    assert [names[s["profileID"]] for s in spaces] == expected


def check(root, http, first, second):
    def verify(app, stage):
        app.page(http.url + "start?session=" + stage)
        fixture["state"](app, http, stage + ".matched_target", "b")
        app.page(http.url + "start?control=" + stage, first)
        fixture["state"](app, http, stage + ".original_separate", "a")

    seed_accounts(Browser(root))
    with Browser(root) as app:
        for space, account in [(first, "a"), (second, "b")]:
            fixture["visit"](app, http, space, "before_" + account)
            fixture["save"](app, http, "before_" + account, account)
        review(app, "conflict")
        review(app, "import")
        verify(app, "import")
        review(app, "rename")
        verify(app, "renamed")
    with AfterImport(root) as app:
        review(app, "retry")
        verify(app, "restart")
        review(app, "google")
        app.page(http.url + "start?google")
        fixture["state"](app, http, "google.independent")
        app.page(http.url + "start?work", second)
        fixture["state"](app, http, "google.owner", "b")
    with AfterImport(root) as app:
        review(app, "google-restart")
        doc = json.loads((app.data / "sidebar.json").read_bytes())
        by_id = {s["id"]: s for s in doc["spaces"]}
        check_profile_names(doc, [by_id[i] for i in doc["spaceOrder"][-3:]], ["Same"] * 3)
        app.page(http.url + "start?google-restart")
        fixture["state"](app, http, "google.independent_after_restart")
    print("PASS import login mapping, conflict rejection, separate sessions and restart")


def check_dia(root):
    source = root / "home/Dia/Workspace.md"
    source.parent.mkdir(mode=0o700)
    browser = Browser(root)
    before = browser.seed_two_profiles()
    seed_accounts(browser)

    def preview(action):
        return app.debug("import preview dia-" + action + ":", importPreview="dia-" + action)

    def wait_for(state):
        deadline = time.monotonic() + 12
        while time.monotonic() < deadline:
            if state in preview("status"):
                return
            time.sleep(.1)
        raise AssertionError("Dia import did not reach " + state)

    with browser as app:
        app.send("action/importData")
        wait_for("step=")
        source.write_text("# Partial")
        preview("load")
        wait_for("failed=true")
        source.write_text("# One\n## Tabs\n### Docs\n#### Guides\n- https://example.test/\n# Two\n## Tabs")
        for attempt in range(2):
            preview("load")
            wait_for("spaces=2 groups=2 tabs=1")
            assert "step=spaces" in preview("review")
            if attempt:
                assert "ready=true" in preview("google")
            assert "step=progress" in preview("apply")
            wait_for("finished=true failed=false")
    with AfterImport(root) as app:
        review(app, "google-restart")
        doc = json.loads((app.data / "sidebar.json").read_bytes())
        assert doc["spaceOrder"][:len(before)] == before
        by_id = {s["id"]: s for s in doc["spaces"]}
        new = [by_id[i] for i in doc["spaceOrder"][len(before):]]
        assert [s["title"] for s in new] == ["One", "Two", "One 2", "Two 2"]
        assert len({s["profileID"] for s in new}) == 4
        check_profile_names(doc, new, ["One", "Two"] * 2)
    print("PASS Dia invalid file retry, full append twice and restart")


if __name__ == "__main__":
    fixture["run"](check)
    with fixture["workspace"]() as root:
        check_dia(root)
