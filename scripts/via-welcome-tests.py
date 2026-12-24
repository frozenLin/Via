"""One-time introduction and opt-in Chat in a disposable signed build."""
from pathlib import Path
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


class NewBrowser(Browser):
    show_welcome = True

    def check_welcome(self):
        # An AppKit sheet may reposition its owner while open. Validate its actual
        # launch state, dismiss it, then check layout and offscreen containment.
        time.sleep(.5)
        options(self, "ai=off chat=false welcome=" + str(self.fresh).lower())
        if self.fresh:
            self.debug(viaOptions="skip")
            time.sleep(.6)



def options(app, expected, action="read"):
    app.debug("Via options " + expected, viaOptions=action)


with workspace() as root:
    first = NewBrowser(root)
    first.fresh = True
    with first as app:
        options(app, "ai=off chat=false welcome=false")
        print("PASS first launch, skip and AI off")
        app.send("action/newTab")
        app.send("commandbar?query=fixture")
        app.debug("command bar target default: via.search fixture", commandBarTarget="default")
        options(app, "ai=off chat=false")
        app.debug("Via panel shown=1 state=idle answer=0", viaPanel="chat")
        options(app, "ai=device", "device")
        app.send("action/newTab")
        app.send("commandbar?query=fixture")
        options(app, "ai=device chat=true")
        options(app, "ai=off", "off")
        app.send("action/newTab")
        app.send("commandbar?query=fixture")
        options(app, "ai=off chat=false")
        print("PASS search unchanged, no Chat by default, opt in and off")
    second = NewBrowser(root)
    second.fresh = False
    with second as app:
        options(app, "ai=off chat=false welcome=false")
        options(app, "ai=off chat=false welcome=true", "hello")
        print("PASS restart skips introduction, manual replay")
