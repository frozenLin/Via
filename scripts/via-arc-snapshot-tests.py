#!/usr/bin/python3
"""Exercise the snapshot command with disposable Arc fixtures, never the system profile."""
from contextlib import closing
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).with_name("via-arc-snapshot.py")
FIXTURE = SCRIPT.parents[1] / "Tests/Fixtures/Arc"
PREFS = "company.thebrowser.Browser.plist"
MARKER = "unpublished-fixture"
SPEC = importlib.util.spec_from_file_location("snapshot", SCRIPT)
snapshot = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(snapshot)


class SnapshotTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix=MARKER)
        self.addCleanup(temp.cleanup)
        self.lab = Path(temp.name).resolve()
        self.arc = self.lab / "Arc"
        self.out = self.lab / "snapshot"
        shutil.copytree(FIXTURE, self.arc)
        self.default = self.arc / "User Data/Default"
        self.history = self.default / "History"
        self.state = self.arc / "User Data/Local State"
        self.sidebar = self.arc / "StorableSidebar.json"

    def invoke(self, *flags, verify=False, ok=True, source=None, output=None):
        result = subprocess.run([sys.executable, "-IB", SCRIPT, "verify" if verify else "create",
                                 "--source", source or self.arc, "--output", output or self.out, *flags],
                                capture_output=True)
        self.assertEqual(result.returncode, 0 if ok else 1, result.stderr)
        self.assertNotIn(MARKER.encode(), result.stdout + result.stderr)
        if not ok and not verify and output is None:
            self.assertFalse(self.out.exists())

    def test_minimal_copy_and_whitelist(self):
        cache = {"Default": {"name": "Test", "extra": MARKER}, "../escape": {"name": MARKER}}
        self.state.write_text(json.dumps({"profile": {"info_cache": cache}, "other": MARKER}))
        (self.default / "Cookies").write_text(MARKER)
        self.invoke()
        self.invoke(verify=True)
        self.assertEqual(self.sidebar.read_bytes(), (self.out / self.sidebar.name).read_bytes())
        filtered = json.loads((self.out / "User Data/Local State").read_bytes())
        self.assertEqual(filtered, {"profile": {"info_cache": {"Default": {"name": "Test"}}}})
        names = {p.name for p in self.out.rglob("*")}
        self.assertFalse(names & {"History", "Extensions", "Cookies", "Preferences", PREFS,
                                  "Default", "SidebarItemsFaviconCache"})
        self.assertEqual(self.out.stat().st_mode & 0o777, 0o700)
        for path in self.out.rglob("*"):
            self.assertFalse(path.stat().st_mode & 0o077)
            if path.is_file():
                self.assertNotIn(MARKER.encode(), path.read_bytes())

    def test_selected_history_and_preferences(self):
        prefs = self.arc / PREFS
        prefs.write_bytes(plistlib.dumps({"modalEnabled": False, "unknown": MARKER,
                                          "tidyTabsEnabled": 1, "topBarURLEnabled": True,
                                          "domainToProfilePreferences": {"example.com": "Default"}}))
        with closing(sqlite3.connect(self.history)) as db:
            db.execute("PRAGMA journal_mode=WAL")
            db.execute("CREATE TABLE extra(value INTEGER)")
            self.invoke("--history", "Default", "--preferences", prefs)
            self.invoke("--preferences", prefs, verify=True)
            self.invoke("--history", "Profile 2", "--preferences", prefs, verify=True, ok=False)
            for suffix in ("", "-wal", "-shm"):
                source = self.default / ("History" + suffix)
                target = self.out / source.relative_to(self.arc)
                self.assertEqual(target.read_bytes(), source.read_bytes())
                self.assertFalse(target.samefile(source))
        self.assertFalse((self.out / "User Data/Profile 2").exists())
        self.assertEqual(plistlib.loads((self.out / PREFS).read_bytes()),
                         {"modalEnabled": False, "topBarURLEnabled": True,
                          "domainToProfilePreferences": {"example.com": "Default"}})

    def test_window_and_archive_settings(self):
        window = "StorableWindows.json"
        prefs = self.arc / PREFS
        for index, (width, threshold) in enumerate(((300.5, "eightHours"), (False, MARKER),
                                                   (float("nan"), None), (float("inf"), "sevenDays"))):
            output = self.lab / f"settings-{index}"
            window_data = {"sidebarViewPreferences": {"sidebarWidth": width, "other": MARKER}, "extra": MARKER}
            (self.arc / window).write_text(json.dumps(window_data))
            key = "autoArchiveTimeThreshold"
            prefs.write_bytes(plistlib.dumps({key: threshold or {}}))
            self.invoke("--preferences", prefs, output=output)
            self.invoke("--preferences", prefs, verify=True, output=output)
            expected = {"sidebarViewPreferences": {"sidebarWidth": width}} if index == 0 else {}
            self.assertEqual(json.loads((output / window).read_bytes()), expected)
            archive = {key: threshold} if index in (0, 3) else {}
            self.assertEqual(plistlib.loads((output / PREFS).read_bytes()), archive)

    def test_changes_and_overwrite(self):
        self.invoke("--history", "Default")
        self.invoke(output=self.out, ok=False)
        (self.default / "History-journal").touch()
        self.invoke(verify=True, ok=False)
        (self.default / "History-journal").unlink()
        self.sidebar.write_bytes(self.sidebar.read_bytes() + b" ")
        self.invoke(verify=True, ok=False)

    def test_changed_snapshot(self):
        self.invoke()
        (self.out / "extra").touch()
        self.invoke(verify=True, ok=False)
        (self.out / "extra").unlink()
        target = self.out / self.sidebar.name
        target.chmod(0o600)
        target.write_text("{}")
        self.invoke(verify=True, ok=False)

    def test_refuse_links_and_special_files(self):
        victim = self.lab / MARKER
        self.sidebar.rename(victim)
        for builder in (lambda: self.sidebar.symlink_to(victim),
                        lambda: os.link(victim, self.sidebar), lambda: os.mkfifo(self.sidebar)):
            builder()
            self.invoke(ok=False)
            self.sidebar.unlink()
        victim.rename(self.sidebar)
        alias = self.lab / "alias"
        alias.symlink_to(self.arc)
        self.invoke(source=alias, ok=False)
        (self.arc / "User Data").rename(self.lab / "holder")
        (self.arc / "User Data").symlink_to(self.lab / "holder")
        self.invoke("--history", "Default", ok=False)

    def test_private_detached_location(self):
        self.invoke(output=self.arc / "nested", ok=False)
        other = self.lab / "other"
        other.mkdir(mode=0o700)
        other.chmod(0o755)
        self.invoke(output=other / "out", ok=False)
        other.chmod(0o700)
        (other / ".git").mkdir()
        self.invoke(output=other / "out", ok=False)
        alias = self.lab / "alias"
        alias.symlink_to(self.lab)
        self.invoke(output=alias / "out", ok=False)
        self.assertFalse((self.lab / "out").exists())

    def test_bad_inputs(self):
        for profile in ("Profile ../" + MARKER, "../Default", "Default/..", "Profile 999"):
            self.invoke("--history", profile, ok=False)
        self.invoke("--preferences", self.state, ok=False)
        self.sidebar.write_bytes(b"{")
        self.invoke(ok=False)
        self.sidebar.unlink()
        self.invoke(ok=False)

    def test_different_owner(self):
        with patch.object(os, "getuid", return_value=os.getuid() + 1):
            with self.assertRaises(snapshot.Refused):
                snapshot.directory(self.arc)
            with self.assertRaises(snapshot.Refused):
                snapshot.transfer(self.sidebar)

    def test_strict_permissions_when_called_as_module(self):
        (self.arc / "StorableWindows.json").unlink()
        self.state.unlink()
        old = os.umask(0o022)
        try:
            snapshot.snapshot(self.arc, self.out, None, ["Default"], False)
        finally:
            os.umask(old)
        self.invoke(verify=True)

    def test_corrupt_manifest(self):
        self.invoke()
        receipt = self.out / snapshot.RECEIPT
        receipt.chmod(0o600)
        data = json.loads(receipt.read_bytes())
        data["history"] = ["../../" + MARKER]
        receipt.write_text(json.dumps(data))
        self.invoke(verify=True, ok=False)

    def test_concurrent_edit_never_publishes(self):
        collect = snapshot.collect

        def changed(*args, **kwargs):
            result = collect(*args, **kwargs)
            self.sidebar.write_bytes(self.sidebar.read_bytes() + b" ")
            return result
        with patch.object(snapshot, "collect", changed):
            with self.assertRaises(snapshot.Refused):
                snapshot.snapshot(self.arc, self.out, None, [], False)
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()
