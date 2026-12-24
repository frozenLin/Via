#!/usr/bin/python3
"""Create or verify a private, offline Arc input directory. No browser or database is opened."""
import argparse
from contextlib import contextmanager, nullcontext
import ctypes
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import stat
import sys
import tempfile

SIDEBAR = "StorableSidebar.json"
STATE = "User Data/Local State"
WINDOWS = "StorableWindows.json"
THRESHOLDS = {"eightHours", "twelveHours", "twentyFourHours", "sevenDays", "thirtyDays",
              "ninetyDays", "oneHundredEightyDays"}
PREFS = "company.thebrowser.Browser.plist"
RECEIPT = ".via-arc-snapshot.json"
PROFILE = re.compile(r"Default|Profile [0-9]+")
# Keep in sync with ArcHabitsImport.arcKeys and ArcImporter.preference.
SWITCHES = {
    "modalEnabled", "shiftClickModalEntryPointEnabled", "disableShiftClickToOpenLinksInModal",
    "globalLittleBrowserHotkeyEnabled", "optionCommandClickLittleArcEntryPointEnabled",
    "tidyTabsEnabled", "renamePinnedTabsEnabled", "renameDownloadsEnabled", "hoverCardsEnabled",
    "askOnPageEnabled", "instantLinksEnabled", "shouldWarnBeforeQuitting",
    "topBarURLEnabled", "toolbarShowFullURLsEnabledPreference",
}
# Darwin O_NOFOLLOW_ANY rejects symlinks in every component, not only the leaf.
NO_LINKS = 0x20000000
READ = os.O_RDONLY | os.O_NONBLOCK | NO_LINKS


class Refused(Exception):
    pass


def require(ok, reason="invalid or unsupported input"):
    if not ok:
        raise Refused(reason)


def directory(path, private=False):
    require(path.is_absolute() and ".." not in path.parts)
    fd = os.open(path, READ | os.O_DIRECTORY)
    try:
        info = os.fstat(fd)
        require(info.st_uid == os.getuid(), "unexpected directory owner")
        if private:
            require(not info.st_mode & 0o077, "snapshot directory must be private")
        return info.st_dev, info.st_ino
    finally:
        os.close(fd)


def profile(name):
    return isinstance(name, str) and PROFILE.fullmatch(name) is not None


def filtered(name, raw):
    if name == PREFS:
        prefs = plistlib.loads(raw)
        require(isinstance(prefs, dict))
        data = {k: v for k, v in prefs.items() if k in SWITCHES and type(v) is bool}
        key = "autoArchiveTimeThreshold"
        threshold = prefs.get(key)
        if isinstance(threshold, str) and threshold in THRESHOLDS:
            data[key] = threshold
        sites = prefs.get("domainToProfilePreferences")
        if isinstance(sites, dict):
            data["domainToProfilePreferences"] = {k: v for k, v in sites.items() if profile(v)}
        return plistlib.dumps(data, fmt=plistlib.FMT_BINARY)
    data = json.loads(raw)
    require(isinstance(data, dict))
    if name == WINDOWS:
        prefs = data.get("sidebarViewPreferences")
        width = prefs.get("sidebarWidth") if isinstance(prefs, dict) else None
        if type(width) not in (float, int) or not math.isfinite(width):
            return b"{}"
        return json.dumps({"sidebarViewPreferences": {"sidebarWidth": width}}).encode()
    if name == STATE:
        cache = data.get("profile", {}).get("info_cache", {})
        safe = {k: {"name": v["name"]} for k, v in cache.items()
                if profile(k) and isinstance(v, dict) and isinstance(v.get("name"), str)}
        return json.dumps({"profile": {"info_cache": safe}}, sort_keys=True).encode()
    if name == SIDEBAR:
        require(isinstance(data.get("sidebar", {}).get("containers"), list), "unrecognized Arc sidebar")
    return raw


def stamp(info):
    return [info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns]


@contextmanager
def reader(path, private=False):
    with os.fdopen(os.open(path, READ), "rb") as source:
        start = os.fstat(source.fileno())
        require(stat.S_ISREG(start.st_mode) and start.st_nlink == 1 and start.st_uid == os.getuid(),
                "expected a regular single-link file owned by this user")
        require(not private or not start.st_mode & 0o077, "insecure snapshot file")
        yield source, start
        require(stamp(os.fstat(source.fileno())) == stamp(start), "input changed while reading")


@contextmanager
def writer(path):
    # All children live under the private staging directory. pathlib's parents=True
    # would apply a different mode to intermediate directories.
    if not path.parent.exists():
        path.parent.parent.mkdir(mode=0o700, exist_ok=True)
        path.parent.mkdir(mode=0o700)
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | NO_LINKS, 0o600), "wb") as out:
        yield out
        out.flush()
        os.fchmod(out.fileno(), 0o400)
        os.fsync(out.fileno())


def transfer(path, destination=None, name=None, private=False):
    """Hash exactly the bytes read. Never open live SQLite files through SQLite."""
    digest = hashlib.sha256()
    expected = digest
    sink = writer(destination) if destination else nullcontext()
    with reader(path, private) as (source, start), sink as out:
        if out and name:
            raw = source.read()
            digest.update(raw)
            data = filtered(name, raw)
            expected = hashlib.sha256(data)
            out.write(data)
        else:
            for block in iter(lambda: source.read(1024 * 1024), b""):
                digest.update(block)
                if out:
                    out.write(block)
    return [stamp(start), digest.hexdigest()], expected.hexdigest()


def collect(source, preferences, selected, destination=None, windows=True):
    files, copies = {}, {}
    checked = set()

    def add(name, *, required=False, history=False):
        path = preferences if name == PREFS else source / name
        target = destination / name if destination else None
        try:
            parents = [path.parent] if name == PREFS else [source / p for p in Path(name).parents]
            for parent in parents:
                if parent not in checked:
                    directory(parent)
                    checked.add(parent)
            files[name], copies[name] = transfer(path, target, None if history else name)
        except FileNotFoundError:
            require(not required, "missing sidebar, preferences or requested history")

    add(SIDEBAR, required=True)
    add("StorableArchiveItems.json")
    add("StorableLinkRouting.json")
    if windows:
        add(WINDOWS)
    add(STATE)
    if preferences is not None:
        add(PREFS, required=True)
    for folder in selected:
        for suffix in ("", "-wal", "-shm", "-journal"):
            add(f"User Data/{folder}/History{suffix}", required=not suffix, history=True)
    return files, copies


def copied(root, files, verify=False):
    expected = {Path(k) for k in files}
    parents = {p for name in expected for p in name.parents}
    for parent in parents:
        directory(root / parent, private=True)
        allowed = {p.name for p in expected | parents if p != Path(".") and p.parent == parent}
        if verify and parent == Path("."):
            allowed.add(RECEIPT)
        require(set(os.listdir(root / parent)) == allowed, "unexpected snapshot files")
    return {k: transfer(root / k, private=True)[1] for k in files}


def snapshot(source, output, preferences, selected, verify):
    require(sys.platform == "darwin" and os.getuid() == os.geteuid(), "macOS user session required")
    src_id = directory(source)
    directory(output.parent, private=True)
    require(output.name not in ("", ".", "..") and output.is_absolute())
    for parent in output.parents:
        require(not os.path.lexists(parent / ".git"), "destination inside a repository")
        st = parent.stat()
        require((st.st_dev, st.st_ino) != src_id, "destination nested in source")
    require(preferences is None or preferences.name == PREFS, "unexpected preferences filename")
    selected = sorted(set(selected))
    if verify:
        directory(output, private=True)
        with reader(output / RECEIPT, private=True) as (handle, info):
            require(info.st_size <= 1024 * 1024)
            receipt = json.load(handle)
        require(receipt["version"] == 1 and receipt["prefs"] == bool(preferences))
        require(not selected or selected == receipt["history"], "history selection differs")
        selected = receipt["history"]
    require(isinstance(selected, list) and len(selected) <= 256 and all(map(profile, selected)),
            "invalid history selection")
    if verify:
        originals, _ = collect(source, preferences, selected, windows=receipt.get("windows", False))
        require(receipt["originals"] == originals, "source has changed")
        require(receipt["copies"] == copied(output, originals, verify=True), "snapshot has changed")
        return len(originals), len(selected)

    require(not os.path.lexists(output), "destination already exists")
    with tempfile.TemporaryDirectory(dir=output.parent, prefix=".via-arc-") as temp:
        stage = Path(temp) / "input"
        stage.mkdir(mode=0o700)
        originals, copies = collect(source, preferences, selected, stage)
        require(copies == copied(stage, originals), "snapshot copy differs")
        require(originals == collect(source, preferences, selected)[0], "source changed during snapshot")
        receipt = dict(version=1, windows=True, history=selected, prefs=bool(preferences), originals=originals, copies=copies)
        with writer(stage / RECEIPT) as out:
            out.write(json.dumps(receipt, sort_keys=True).encode())
        # Darwin RENAME_EXCL. A concurrent creator wins without being overwritten.
        require(ctypes.CDLL(None).renamex_np(os.fsencode(stage), os.fsencode(output), 4) == 0,
                "could not publish a new snapshot")
    return len(originals), len(selected)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        raise Refused("invalid arguments; see --help")


def main():
    os.umask(0o077)
    parser = Parser(description=__doc__, allow_abbrev=False)
    parser.add_argument("operation", choices=["create", "verify"])
    parser.add_argument("--source", type=Path, required=True, help="absolute Arc support folder")
    parser.add_argument("--output", type=Path, required=True, help="new folder under a private directory outside Git")
    parser.add_argument("--preferences", type=Path, help="absolute path to Arc preferences; only known fields retained")
    parser.add_argument("--history", action="append", default=[], help="Default or Profile N, repeat per selected profile")
    args = parser.parse_args()
    count, histories = snapshot(args.source, args.output, args.preferences, args.history, args.operation == "verify")
    print(f"Arc snapshot {args.operation} OK, {count} files, {histories} history profiles")


if __name__ == "__main__":
    try:
        main()
    except Refused as exc:
        sys.exit(f"Arc snapshot refused: {exc}")
    except Exception:
        sys.exit("Arc snapshot failed. Check input format, file permissions and available space.")
