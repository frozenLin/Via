#!/usr/bin/env python3
"""Exercise the Git guards in a disposable repository, without network access."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

guard = Path(__file__).resolve().with_name("via-privacy.py")
env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull)


def git(*args):
    return subprocess.run(["git", *args], env=env, capture_output=True, check=True).stdout.strip()


def check(ok, *args, data=b"", extra=None):
    result = subprocess.run([sys.executable, "-I", guard, *args], input=data, env={**env, **(extra or {})},
                            capture_output=True)
    if result.returncode != int(not ok) or b"incomplete" in result.stderr or b"fixture-name" in result.stderr:
        raise RuntimeError("Unexpected privacy guard result or unredacted output")


with tempfile.TemporaryDirectory() as folder:
    os.chdir(folder)
    git("init", "-q")
    git("config", "user.name", "via-test")
    git("config", "user.email", "via-test@users.noreply.github.com")
    path = Path("sample.txt")
    path.write_text("ordinary change\n")
    git("add", path)
    check(True)
    check(False, extra={"GIT_AUTHOR_EMAIL": "fixture-name@example.org"})
    check(False, extra={"GITLEAKS_BIN": "absent-via-scanner"})
    git("commit", "-qm", "baseline")
    start = git("rev-parse", "HEAD")
    sensitive = "/" + "Users" + "/fixture-name/example"
    Path("message").write_text(sensitive)
    check(False, "--message", "message")
    Path("message").write_text("Add offline checks")
    check(True, "--message", "message")
    for raw in (b"binary\0data", sensitive.encode(), sensitive.replace("/", "%2F").encode()):
        path.write_bytes(raw)
        git("add", path)
        check(False)
    git("commit", "-qm", "temporary change")
    path.write_text("restored\n")
    git("commit", "-qam", "clean working tree")
    end = git("rev-parse", "HEAD")
    for base, ok in [(start, False), (git("rev-parse", "HEAD^"), True)]:
        check(ok, "--push", "via", data=b"HEAD " + end + b" refs/heads/main " + base + b"\n")
    Path("brand/via-icons").mkdir(parents=True)
    for name in ("brand/via-demo.gif", "ViaGoogle-Default.json", "ViaGoogle-Accounts.json", "brand/via-icons/via-blue.png", "brand/via-icons/unreviewed.png", ".env", "via-notes-default-0000.json", "StorableSidebar.json", "StorableArchiveItems.json",
                 "History-journal", "History-wal", "History-shm", "company.thebrowser.Browser.plist",
                 ".via-arc-snapshot.json", "arc-origins.json", "Secure Preferences", "extension-profiles.json", "settings.json.bak"):
        Path(name).write_text("synthetic\n")
        git("add", "-f", name)
        check(False)
        git("reset", "--quiet", "--", name)
print("Via Git guards passed 28 checks")
