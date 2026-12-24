"""End-to-end on synthetic pages, with real local providers and a real sheet in an offscreen ViaTest."""
from pathlib import Path
import runpy
import sys
import time

fixtures = runpy.run_path(str(Path(__file__).with_name("via-login-tests.py")))


def review(root, http, first, second):
    titles = ["ROS2导航", "ROS2 robot navigation", "Linux Ubuntu drivers", "Linux systemd",
              "Figma components", "Figma design", "Sign in to Linux"]
    with fixtures["Browser"](root) as app:
        for index, title in enumerate(titles):
            app.page(http.url + "start?page=" + str(index), first)
            app.debug("renamed selected tab: " + title, renameSelectedTab=title)
        start = len(app.log())
        app.debug(viaReview="cancel")
        app.wait("Via review groups=3 cancel=true", start)
        time.sleep(1)
        assert "reviewed " not in app.log()[start:]
        print("PASS cancel leaves the tabs available")
        start = len(app.log())
        app.debug(viaReview="partial")
        app.wait("Tidy Tabs: reviewed 4 tabs", start)
        app.debug(undoTidy=1)
        time.sleep(.6)
        print("PASS selected 2 of 3 groups and undid grouping")
        start = len(app.log())
        app.debug(viaReview="apply")
        app.wait("Tidy Tabs: reviewed 6 tabs", start)
        app.debug(undoTidy=1)
        time.sleep(.6)
        print("PASS 6 of 7 pages grouped, login excluded, undo restores eligibility")
        if "--qwen" in sys.argv:
            app.debug("Via options ai=device", viaOptions="device")
            start = len(app.log())
            app.debug(viaReview="qwen")
            app.wait("Tidy Tabs: reviewed ", start, 95)
            logs = app.log()[start:]
            assert "offline topics" not in logs and "on-device model" not in logs
            print("PASS local Qwen supplied the reviewed groups without fallback")


if __name__ == "__main__":
    fixtures["run"](review)
