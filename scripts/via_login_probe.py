"""Background test commands confined to a signed ViaTest and fresh temporary workspaces."""
import json
import os
import plistlib
import re
import subprocess
import time
from contextlib import contextmanager
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote, urlencode, urlsplit


REPO = Path(__file__).resolve().parents[1]
APP = REPO / "build/ViaTest.app"
EXE = APP / "Contents/MacOS/ViaTest"
_active = set()


def validate():
    if not __debug__ or EXE.resolve() != EXE or not os.access(EXE, os.X_OK):
        raise RuntimeError("Requires a ViaTest bundle and enabled Python assertions")
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    if (info.get("CFBundleIdentifier") != "com.leyontech.via.test"
            or info.get("CFBundleExecutable") != "ViaTest" or info.get("ViaEngineMode") != "source"):
        raise RuntimeError("Requires the isolated ViaTest source build")
    version = re.search(r"(?m)^  VERSION=([0-9.]+)\n  BUILD_NUMBER=(\d+)$", (REPO / "scripts/dev.sh").read_text())
    if not version or version.groups() != (info.get("CFBundleShortVersionString"), info.get("CFBundleVersion")):
        raise RuntimeError("Rebuild ViaTest for this checkout before running the browser tests")
    built = EXE.stat().st_mtime_ns
    if any(f.stat().st_mtime_ns > built for folder in ("Sources/Cra", "Packages/CraCore/Sources")
           for f in (REPO / folder).rglob("*.swift")):
        raise RuntimeError("ViaTest predates the app sources. Rebuild it before launching the tests")
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "--deep", APP],
                   check=True, capture_output=True)


@contextmanager
def workspace():
    validate()
    tmp = subprocess.check_output(["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
    if not tmp.startswith("/"):
        raise RuntimeError("No system temporary directory")
    with TemporaryDirectory(dir=tmp, prefix="via-qa-") as folder:
        root = Path(folder).resolve()
        for name in ("data", "home", "home/Downloads"):
            (root / name).mkdir(mode=0o700)
        # Let SidebarStore create Via's actual first-run settings. A partial
        # settings file silently substitutes upstream defaults for missing fields.
        _active.add(root)
        try:
            yield root
        finally:
            _active.remove(root)


class Browser:
    expected_layout = "Via QA offscreen=1 appearance=1"
    show_welcome = False

    def __init__(self, root, *, display_test=False):
        if root not in _active or root.resolve() != root:
            raise RuntimeError("A temporary ViaTest workspace is required")
        self.root = root
        self.display_test = display_test
        self.data = root / "data"
        self.cmd = root / "commands"
        self.output = root / "browser.log"

    def seed_two_profiles(self):
        # Keep the two identities, but match ViaPalette and ViaSpaceIcons on first launch.
        # viaQAState compares these fixtures to the running app's actual presets.
        doc = json.loads((REPO / "Tests/Fixtures/TwoProfiles/sidebar.json").read_bytes())
        styles = [("square.grid.2x2.fill", ["#2B4053", "#38566D"]),
                  ("square.stack.3d.up.fill", ["#2B5345", "#386D5B"])]
        for index, space in enumerate(doc["spaces"]):
            symbol, colors = styles[index]
            space.update(emoji="", symbol=symbol, theme=dict(colors=colors, intensity=1, noise=0, appearance="dark"))
        with (self.data / "sidebar.json").open("x") as stream:
            os.fchmod(stream.fileno(), 0o600)
            json.dump(doc, stream)
        return doc["spaceOrder"]

    def __enter__(self):
        if self.root not in _active or self.data.resolve() != self.data:
            raise RuntimeError("Expired or redirected workspace")
        home = self.root / "home"
        env = {k: os.environ[k] for k in ("HOME", "USER", "LOGNAME", "PATH", "LANG", "LC_CTYPE", "TMPDIR")
               if k in os.environ}
        env.update(CRA_AGENT_CONFIG_HOME=str(home), CRA_ARC_DIR=str(home / "Arc"), CRA_DIA_DIR=str(home / "Dia"),
                   CRA_TEST_DOWNLOADS_DIR=str(home / "Downloads"), CRA_DATA_DIR=str(self.data),
                   CRA_TEST_BACKGROUND="1", CRA_TEST_IGNORE_POINTER="1", CRA_VIA_TEST_QUIET="1", CRA_COMMAND_FILE=str(self.cmd))
        if self.display_test:
            # CADisplayLink stops offscreen. Keep the fixture behind other apps on a real display.
            del env["CRA_VIA_TEST_QUIET"]
            env.update(CRA_TEST_SCREEN="main", CRA_TEST_REDUCE="off")
        if self.show_welcome:
            env["CRA_VIA_WELCOME"] = "1"
        self.cmd.write_text("")
        with self.output.open("w") as log:
            self.process = subprocess.Popen([EXE, "--proxy-server=http://127.0.0.1:9"],
                                            env=env, stdout=log, stderr=log)
        try:
            self.wait("reads commands from CRA_COMMAND_FILE", 0, 25)
            if self.show_welcome:
                self.check_welcome()
            if self.display_test:
                return self
            # Observe a settled window instead of sampling the first layout only.
            deadline = time.monotonic() + 9
            while True:
                row = self.debug("Via QA offscreen=", viaQAState=1)
                if self.expected_layout in row:
                    break
                if time.monotonic() >= deadline:
                    raise RuntimeError("ViaTest did not reach the expected offscreen layout")
                time.sleep(.25)
            return self
        except BaseException:
            self.stop()
            raise

    def check_welcome(self):
        raise NotImplementedError

    def __exit__(self, *args):
        self.stop()

    def stop(self):
        if self.process.poll() is None:
            try:
                self.debug(quit=1)
                self.process.wait(timeout=15)
            finally:
                if self.process.poll() is None:
                    self.process.kill()
                    self.process.wait()
        if self.process.returncode:
            raise RuntimeError("ViaTest exited abnormally")

    def log(self):
        return self.output.read_text(errors="replace")

    def wait(self, target, start, timeout=8):
        end = time.monotonic() + timeout
        while self.process.poll() is None and time.monotonic() < end:
            for line in self.log()[start:].splitlines():
                if target in line:
                    return line
            time.sleep(.05)
        raise TimeoutError("ViaTest did not produce the expected event")

    def send(self, command, target=None):
        start = len(self.log())
        with self.cmd.open("a") as stream:
            stream.write("cra://" + command + "\n")
        if target:
            return self.wait(target, start)

    def debug(self, target=None, **options):
        return self.send("debug?" + urlencode(options, quote_via=quote), target)

    def cdp(self, method, **params):
        return self.debug("Cra cdp " + method + " →", cdp=method, params=json.dumps(params))

    def page(self, url, sid=None, private=False):
        parsed = urlsplit(url)
        if (parsed.scheme != "http" or parsed.hostname not in ("127.0.0.1", "localhost")
                or not parsed.port or parsed.username is not None or parsed.password is not None):
            raise ValueError("Only a loopback fixture is permitted")
        if private:
            self.debug("loaded (incognito) (HTTP 200)", incognitoWindow=url)
        else:
            options = dict(url=url)
            if sid:
                options["space"] = sid
            self.send("open?" + urlencode(options), "loaded " + parsed.hostname + " (HTTP 200)")
        time.sleep(.35)
