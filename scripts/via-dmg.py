#!/usr/bin/env python3
"""Build a signed disk image from a stapled Via, then verify both distribution paths."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
GUIDE = ROOT / "docs/Via/INSTALL.txt"
IMAGE = "Via-arm64.dmg"
ZIP = "Via-notarized.zip"
CHECKSUMS = "SHA256SUMS.txt"


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "scripts" / (name + ".py"))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


release = load("via-release")
run, require = release.tool, release.require


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def contents(app):
    require(app.is_dir() and not app.is_symlink(), "Invalid package root.")
    app = app.resolve(strict=True)
    files = {}
    for path in app.rglob("*"):
        require(path.name not in {".DS_Store", ".git", ".env", "Cookies", "Login Data", "History",
                                  "Local State", "sidebar.json", "via-storage-v1"}
                and path.suffix.lower() not in {".key", ".p8", ".p12", ".aea", ".sqlite", ".log", ".keychain-db"},
                "Unexpected local file in app.")
        if path.is_symlink():
            require(app in path.resolve(strict=True).parents, "External package link.")
            value = ("link", os.readlink(path))
        elif path.is_dir():
            value = ("directory",)
        else:
            require(path.is_file(), "Unexpected package member.")
            value = ("file", digest(path), bool(path.stat().st_mode & 0o111))
        files[path.relative_to(app)] = value
    return files


def notices(app):
    root = app / "Contents/Resources"
    require((root / "licenses/Upstream-MIT.txt").read_bytes() == (ROOT / "LICENSE").read_bytes(), "Cra license missing.")
    for name in ("licenses/Chromium.txt", "licenses/Chromium-Credits.html", "mia/LICENSE-mermaid",
                 "mia/NOTICE-mermaid", "mia/LICENSE-katex", "mia/LICENSE-highlight", "mia/LICENSE-markdown-it"):
        require((root / name).stat().st_size > 0, "Missing third-party notice.")
    info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    require(info["NSAppDataUsageDescription"].startswith("Via ") and
            info["LSMinimumSystemVersion"] == "14.0", "Check import text and installer requirements.")


def create(app, image):
    require(not image.exists() and not image.is_symlink(), "Image already exists.")
    # Validate the selected certificate, then give codesign its macOS keychain selector.
    release.identity()
    selector = os.environ["VIA_SIGN_IDENTITY"].upper()
    with tempfile.TemporaryDirectory(dir=app.parent) as folder:
        stage = Path(folder) / "payload"
        stage.mkdir()
        run("/usr/bin/ditto", "--norsrc", "--noextattr", "--noacl", app, stage / "Via.app")
        (stage / "Applications").symlink_to("/Applications")
        (stage / GUIDE.name).write_bytes(GUIDE.read_bytes())
        tmp = stage.parent / IMAGE
        run("/usr/bin/hdiutil", "create", "-volname", "Via", "-format", "UDZO", "-fs", "HFS+",
            "-srcfolder", stage, tmp)
        run("/usr/bin/codesign", "--sign", selector, "--timestamp", "--identifier", release.BUNDLE + ".image", tmp)
        os.link(tmp, image)


def verify_image(app, image, expected, ticket):
    require(image.is_file() and not image.is_symlink(), "Missing disk image.")
    run("/usr/bin/codesign", "--verify", "--strict", "-R=identifier \"" + release.BUNDLE + ".image\" and "
        + release.DEVELOPER_ID, image)
    require(release.team_id(release.signature(image)) == release.team_id(release.signature(app)),
            "Image and app teams differ.")
    if ticket:
        run("/usr/bin/xcrun", "stapler", "validate", image)
        run("/usr/sbin/spctl", "--assess", "--type", "open", "--context", "context:primary-signature", image)
    run("/usr/bin/hdiutil", "verify", image)
    with tempfile.TemporaryDirectory(dir=app.parent) as tmp:
        mount = Path(tmp) / "volume"
        mount.mkdir()
        run("/usr/bin/hdiutil", "attach", "-nobrowse", "-noautoopen", "-readonly", "-mountpoint", mount, image)
        try:
            require({x.name for x in mount.iterdir() if x.name not in {".Trashes", ".fseventsd", ".Spotlight-V100"}} ==
                    {"Via.app", GUIDE.name, "Applications"}, "Unexpected visible installer content.")
            require(os.readlink(mount / "Applications") == "/Applications"
                    and not (mount / GUIDE.name).is_symlink()
                    and (mount / GUIDE.name).read_bytes() == GUIDE.read_bytes(), "Unexpected installation guide or link.")
            require(contents(mount / "Via.app") == expected, "Disk image payload changed.")
            # Simulate copying to Applications without launching or modifying the installed browser.
            copy = Path(tmp) / "Via.app"
            run("/usr/bin/ditto", mount / "Via.app", copy)
            release.verify(copy, ticket=True)
            require(contents(copy) == expected, "Copied application differs from the signed build.")
        finally:
            run("/usr/bin/hdiutil", "detach", mount)


def verify_zip(archive, expected):
    require(archive.is_file() and not archive.is_symlink(), "Missing update ZIP.")
    checker = load("via-security-check")
    checker.policy(ROOT, True)
    import via_auto_update
    with tempfile.TemporaryDirectory(dir=archive.parent) as tmp:
        local = Path(tmp) / ZIP
        run("/usr/bin/ditto", "--norsrc", "--noextattr", "--noacl", archive, local)
        app = via_auto_update.unpack(local)
        release.verify(app, ticket=True)
        require(contents(app) == expected, "Updater payload differs from disk image.")


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("create", "submit", "finish", "verify"))
    parser.add_argument("app", type=Path)
    parser.add_argument("--submit-to-apple", action="store_true")
    args = parser.parse_args()
    require((args.action == "submit") == args.submit_to_apple, "Apple upload requires an explicit submit action and flag.")
    app = args.app.absolute()
    release.check_stage(app)
    release.verify(app, ticket=True)
    notices(app)
    image, archive, sums = (app.parent / name for name in (IMAGE, ZIP, CHECKSUMS))
    if args.action == "create":
        release.verify(app, ticket=False)
        create(app, image)
    if args.action == "finish":
        require(image.is_file() and not image.is_symlink(), "Missing disk image.")
        run("/usr/bin/xcrun", "stapler", "staple", image)
    expected = contents(app)
    verify_image(app, image, expected, ticket=args.action in ("finish", "verify"))
    if args.action == "submit":
        profile = os.environ.get("VIA_NOTARY_PROFILE", "")
        require(profile.strip() and not profile.startswith("-"), "Select a Keychain profile.")
        status = json.loads(run("/usr/bin/xcrun", "notarytool", "submit", image, "--keychain-profile", profile,
                                "--wait", "--output-format", "json"))
        require(status.get("status") == "Accepted", "Check the original Apple submission before retrying.")
        print("Image accepted. Run finish to staple and verify.")
        return
    verify_zip(archive, expected)
    if args.action != "create":
        data = "".join(digest(path) + "  " + path.name + "\n" for path in (image, archive))
        if args.action == "finish" and not sums.exists():
            with sums.open("x") as f:
                f.write(data)
        require(not sums.is_symlink() and sums.read_bytes() == data.encode(), "Checksum mismatch.")
    print("Verified the signed app, mounted image, installed copy and update ZIP.")


if __name__ == "__main__":
    try:
        main()
    except release.Refusal as exc:
        sys.exit("Via distribution: " + str(exc))
    except Exception:
        sys.exit("Via distribution stopped. Check the stage, requested action and local tools.")
