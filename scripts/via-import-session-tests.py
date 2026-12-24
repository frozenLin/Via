"""Use only disposable ViaTest profiles and a loopback fixture. Never contact Google."""
from pathlib import Path
import runpy

fixture = runpy.run_path(str(Path(__file__).with_name("via-login-tests.py")))
Browser = fixture["Browser"]


class AfterImport(Browser):
    # Three imported spaces no longer match the fresh install palette, but layout must be current.
    expected_layout = "Via QA offscreen=1 appearance=0 layout=true palette=false home=true"


def review(app, choice):
    app.debug("Via import session verified=true", viaImportSession=choice)


def check(root, http, first, second):
    def verify(app, stage):
        app.page(http.url + "start?session=" + stage)
        fixture["state"](app, http, stage + ".matched_target", "b")
        app.page(http.url + "start?control=" + stage, first)
        fixture["state"](app, http, stage + ".original_separate", "a")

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
    print("PASS import login mapping, conflict rejection, separate sessions and restart")


if __name__ == "__main__":
    fixture["run"](check)
