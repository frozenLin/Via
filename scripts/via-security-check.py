#!/usr/bin/env python3
"""Via security status, one-shot checks and an optional daily per-user job."""
import argparse
import datetime
import fcntl
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import pwd
import re
import shutil
import stat
import subprocess
import sys
import tempfile

REPO = "frozenLin/Via"
REPO_ID = 1508327917
LABEL = "com.leyontech.via.security-check"
HOME = Path(pwd.getpwuid(os.getuid()).pw_dir)
SUPPORT = HOME / "Library/Application Support/Via Security Checks"
PLIST = HOME / "Library/LaunchAgents" / (LABEL + ".plist")
SCRIPT = Path(__file__).name
DOMAIN = "gui/" + str(os.getuid())
PATH = "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"


def require(ok):
    if not ok:
        raise ValueError()


def environment():
    return dict(PATH=PATH, HOME=str(HOME), LC_ALL="C", GH_NO_UPDATE_NOTIFIER="1",
                GH_NO_EXTENSION_UPDATE_NOTIFIER="1", GH_PROMPT_DISABLED="1", DO_NOT_TRACK="1")


def github(endpoint, fields):
    # gh uses its locally configured GitHub account. No environment token, remote URLs or release text.
    gh = shutil.which("gh", path=PATH)
    require(gh)
    response = subprocess.run([gh, "api", "--hostname", "github.com", "--method", "GET",
                               "repos/" + REPO + endpoint, "--jq", fields], cwd="/", timeout=25,
                              capture_output=True, stdin=subprocess.DEVNULL, check=True, env=environment())
    require(len(response.stdout) <= 512 * 1024)
    return json.loads(response.stdout)


def candidate():
    repo = github("", "{id,full_name,private,visibility}")
    require(isinstance(repo, dict) and repo.get("full_name") == REPO and
            type(repo.get("id")) is int and repo["id"] == REPO_ID and
            type(repo.get("private")) is bool and
            repo.get("visibility") == ("private" if repo["private"] else "public"))
    rows = github("/releases?per_page=100", "[.[]|{draft,prerelease,tag_name,assets:[.assets[]|{name,state,size,digest}]}]")
    require(isinstance(rows, list) and len(rows) <= 100)
    versions = {}
    for row in rows:
        require(type(row["draft"]) is bool and type(row["prerelease"]) is bool)
        if row["draft"] or row["prerelease"]:
            continue
        tag = row["tag_name"]
        require(isinstance(tag, str) and re.fullmatch(r"v(?:0|[1-9][0-9]{0,8})(?:\.(?:0|[1-9][0-9]{0,8})){2}", tag))
        version = tuple(map(int, tag[1:].split(".")))
        require(version not in versions)
        versions[version] = row
    if not versions:
        return None
    version = max(versions)
    row = versions[version]
    assets = [a for a in row["assets"] if a["name"] == "Via-notarized.zip"]
    require(len(assets) == 1 and assets[0]["state"] == "uploaded")
    size, digest = assets[0]["size"], assets[0]["digest"]
    require(type(size) is int and 0 < size <= 1024**3 and
            isinstance(digest, str) and re.fullmatch("sha256:[0-9a-f]{64}", digest))
    return version, row["tag_name"], digest[7:], size


def apply(*args):
    import via_auto_update
    return via_auto_update.apply(*args)


def evaluate(api, automatic):
    state = dict(utc=datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
                 release="error", chrome="error", automatic=automatic)
    try:
        installed = api.inspect_app(api.via_install.BUILD / "Via.app")
        state.update(via=api.show(installed.version), chromium=api.show(installed.engine),
                     developerID=installed.distribution)
    except Exception:
        return state
    try:
        broad, latest = api.stable()
        state.update(broad=api.show(broad), latest=api.show(latest),
                     chrome="behind" if installed.engine < broad else
                            "rolling" if installed.engine < latest else "current")
    except Exception:
        pass  # An upstream outage should not suppress Via's own security notifications.
    try:
        item = candidate()
        if not item:
            state["release"] = "none"
        else:
            state["candidate"] = item[1]
            if item[0] <= installed.version:
                state["release"] = "no_newer"
            elif not automatic:
                state["release"] = "available"
            elif not installed.distribution:
                state["release"] = "blocked"
            else:
                result = apply(*item)
                require(result in ("installed", "busy", "deferred", "unchanged"))
                state["release"] = result
    except Exception:
        pass  # Never include remote diagnostics, local paths or identity details in state.
    return state


def trusted(path, file=False):
    require(path.is_absolute() and path.resolve(strict=True) == path)
    for node in (path, *path.parents):
        s = node.lstat()
        require(s.st_uid in (0, os.getuid()) and not (s.st_mode & 0o022))
        if file and node == path:
            require(stat.S_ISREG(s.st_mode) and s.st_nlink == 1)
        else:
            require(stat.S_ISDIR(s.st_mode))


def dependencies(auto):
    scripts = [SCRIPT, "via-update.py", "via_install.py", "via-release.py", "helper-entitlements.sh",
               "check-hardened-runtime.sh", "check-load-paths.sh", "macho-files.sh"]
    if auto:
        scripts.append("via_auto_update.py")
    return ["scripts/" + name for name in scripts] + [
        "resources/" + name + ".entitlements" for name in ("Cra","CraHelperJIT","CraHelperPlugin")]


def pin(root, auto):
    # The scheduled copy checks all project code before importing any of it.
    h = hashlib.sha256()
    for relative in dependencies(auto):
        path = root / relative
        trusted(path, file=True)
        h.update(hashlib.sha256(path.read_bytes()).digest())
    return h.hexdigest()


def launch(action, target):
    return subprocess.run(["/bin/launchctl", action, *target], capture_output=True, timeout=30).returncode == 0


def job(root, auto, digest):
    args = ["/usr/bin/python3", "-IB", str(SUPPORT / SCRIPT), "check", "--scheduled", str(root), digest]
    if auto:
        args.append("--auto-install")
    return dict(Label=LABEL, ProgramArguments=args, ProcessType="Background",
                StartCalendarInterval=dict(Hour=10, Minute=30), EnvironmentVariables=dict(PATH=PATH))


def registration(root):
    if not PLIST.exists() and not PLIST.is_symlink():
        return None
    trusted(PLIST, file=True)
    require(PLIST.stat().st_uid == os.getuid() and PLIST.stat().st_size < 16384)
    record = plistlib.loads(PLIST.read_bytes())
    args = record["ProgramArguments"]
    require(record == job(root, "--auto-install" in args, args[6]) and re.fullmatch("[a-f0-9]{64}", args[6]))
    return record


def write_new(path, data):
    with path.open("xb") as output:
        os.fchmod(output.fileno(), 0o600)
        output.write(data)


def register(root, auto, digest):
    require(digest == pin(root, auto))
    trusted(PLIST.parent.parent)
    PLIST.parent.mkdir(mode=0o700, exist_ok=True)
    trusted(PLIST.parent)
    require(registration(root) is None)
    helper = SUPPORT / SCRIPT
    write_new(helper, (root / "scripts" / SCRIPT).read_bytes())
    try:
        write_new(PLIST, plistlib.dumps(job(root, auto, digest)))
        try:
            require(launch("bootstrap", [DOMAIN, str(PLIST)]))
        except BaseException:
            PLIST.unlink()
            raise
    except BaseException:
        helper.unlink()
        raise


def unregister(root):
    require(registration(root))
    service = DOMAIN + "/" + LABEL
    if launch("print", [service]):
        require(launch("bootout", [service]))
    PLIST.unlink()
    (SUPPORT / SCRIPT).unlink(missing_ok=True)


def save(state):
    with tempfile.NamedTemporaryFile(dir=SUPPORT, delete=False) as tmp:
        tmp.write(json.dumps(state, sort_keys=True).encode())
    Path(tmp.name).replace(SUPPORT / "state.json")


def status(root):
    record = registration(root)
    info = dict(registered=bool(record), loaded=launch("print", [DOMAIN + "/" + LABEL]))
    if record:
        args = record["ProgramArguments"]
        auto = "--auto-install" in args
        helper = SUPPORT / SCRIPT
        try:
            trusted(helper, file=True)
            pinned = pin(root, auto) == args[6] and helper.read_bytes() == (root / "scripts" / SCRIPT).read_bytes()
        except (OSError, ValueError):
            pinned = False
        info.update(automatic=auto, pinned=pinned)
    file = SUPPORT / "state.json"
    if file.exists():
        trusted(file, file=True)
        require(file.stat().st_size < 4096)
        info["last"] = json.loads(file.read_bytes())
    print(json.dumps(info, sort_keys=True))


def notification(message):
    # Only fixed local strings reach osascript.
    try:
        subprocess.run(["/usr/bin/osascript","-e", 'display notification "' + message + '" with title "Via"'],
                       capture_output=True, timeout=10)
    except (OSError, subprocess.TimeoutExpired):
        pass


def policy(root, auto):
    # Resolve only the pinned source files, not cached bytecode or neighboring packages.
    previous = sys.path[:]
    sys.pycache_prefix = "/dev/null"
    try:
        names = ["via_install", "via-update"] + (["via_auto_update"] if auto else [])
        for name in names:
            key = name.replace("-", "_")
            spec = importlib.util.spec_from_file_location(key, root / "scripts" / (name + ".py"))
            module = sys.modules[key] = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            sys.path[:] = previous
        return sys.modules["via_update"]
    finally:
        sys.path[:] = previous


def main():
    os.umask(0o077)
    require(os.getuid() == os.geteuid() != 0 and sys.flags.isolated)
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("action", nargs="?", choices=("check","status","install","uninstall"), default="status")
    parser.add_argument("--auto-install", action="store_true", help="Only for verified Developer ID updates")
    parser.add_argument("--scheduled", nargs=2, help=argparse.SUPPRESS)
    args = parser.parse_args()
    auto = args.auto_install
    require(not auto or args.action in ("check","install"))
    os.environ.clear()
    os.environ.update(environment())
    root = Path(__file__).resolve().parents[1]
    if args.scheduled:
        root = Path(args.scheduled[0])
        require(args.action == "check" and Path(__file__) == SUPPORT / SCRIPT)
        require(registration(root) == job(root, auto, args.scheduled[1]))
    if args.action == "status":
        status(root)
        return 0
    trusted(SUPPORT.parent)
    SUPPORT.mkdir(mode=0o700, exist_ok=True)
    trusted(SUPPORT)
    require(SUPPORT.stat().st_uid == os.getuid() and not SUPPORT.stat().st_mode & 0o077)
    fd = os.open(SUPPORT, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if args.action == "uninstall":
            unregister(root)
            return 0
        digest = pin(root, auto)
        require(not args.scheduled or digest == args.scheduled[1])
        trusted(root / "build")
        api = policy(root, auto)
        if args.action == "install":
            installed = api.inspect_app(root / "build/Via.app")
            require(not auto or installed.distribution)
            register(root, auto, digest)
            return 0
        state = evaluate(api, auto)
        save(state)
        print(json.dumps(state, sort_keys=True))
        failed = "error" in (state["release"], state["chrome"]) or state["release"] == "blocked"
        pending = state["chrome"] == "behind" or state["release"] in ("busy","deferred","available")
        if args.scheduled:
            if failed:
                notification("安全检查未完成，请查看本机状态。")
            elif state["release"] == "installed":
                notification("已安装经过验证的 Via 更新。")
            elif pending:
                notification("发现待处理的 Via 或 Chromium 更新，请查看本机状态。")
        return 1 if failed else 3 if pending else 0
    finally:
        os.close(fd)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:
        if "--scheduled" in sys.argv:
            notification("安全检查已暂停，请核对本机脚本、权限与注册状态。")
        sys.exit("Via security check stopped. Verify local prerequisites and the registered project.")
