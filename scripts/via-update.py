#!/usr/bin/env python3
"""Audit a signed Via application or install an explicit local update while Via is closed."""
import argparse
from dataclasses import dataclass
import hashlib
import http.client
import json
import mmap
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import via_install

APP_ID = "com.leyontech.via"
CHROME = "versionhistory.googleapis.com"
PREFIX = "chrome/platforms/mac_arm64/channels/stable/versions/"
SIGN = "/usr/bin/codesign"


class Refusal(Exception):
    """Only report generic failures. Tool stderr can expose signing identities or paths."""


def require(condition, message):
    if not condition:
        raise Refusal(message)


def run(*args):
    result = subprocess.run(args, capture_output=True, timeout=120, env={**os.environ, "LC_ALL": "C"})
    require(result.returncode == 0, "System verification or copy failed: " + Path(args[0]).name)
    return result


@dataclass(frozen=True, repr=False)
class Build:
    version: tuple
    number: int
    engine: tuple
    revision: str
    distribution: bool
    certificate: bytes
    requirement: bytes
    team: bytes
    permissions: dict
    hashes: dict

    def summary(self):
        channel = "Developer ID" if self.distribution else "development"
        return f"Via {show(self.version)} ({self.number}), {channel}, Chromium {show(self.engine)}, {len(self.hashes)} code slices"


def show(parts):
    return ".".join(map(str, parts))


def version(raw, count):
    numeric = r"(?:0|[1-9][0-9]{0,8})"
    require(isinstance(raw, str) and re.fullmatch(r"\.".join([numeric] * count), raw), "Invalid version")
    return tuple(map(int, raw.split(".")))


def manifest(info):
    distribution = info.get("ViaDistribution", False)
    require(info["CFBundleIdentifier"] == APP_ID and info["CFBundleExecutable"] == "Via"
            and info["ViaEngineMode"] == "source" and type(distribution) is bool
            and not info.get("SUFeedURL") and not info.get("NSAppleScriptEnabled")
            and (distribution or not (info.get("CFBundleURLTypes") or info.get("CFBundleDocumentTypes"))),
            "Unexpected product, mode or launch surface")
    return version(info["CFBundleShortVersionString"], 3), version(info["CFBundleVersion"], 1)[0], distribution


def engine(contents):
    record = json.loads((contents / "Resources/engine-source").read_bytes())
    tag, revision = record["tag"], record["revision"]
    parts = version(tag, 4)
    require(record["mode"] == "source" and record["product"] == "Via" and record["arch"] == "arm64"
            and record["keychain"] == "Via Safe Storage" and re.fullmatch("[a-f0-9]{40}", revision)
            and all(re.fullmatch("[a-f0-9]{64}", record[k]) for k in ("inputs", "framework", "gn")),
            "Invalid source receipt")
    # The receipt's framework hash was made before signing. The app signature seals the packaged copy.
    framework = contents / "Frameworks/Cra Framework.framework"
    folder = framework / "Versions" / tag
    require((framework / "Versions/Current").resolve() == folder
            and (framework / "Cra Framework").resolve() == folder / "Cra Framework",
            "Engine links do not select the recorded version")
    info = plistlib.loads((folder / "Resources/Info.plist").read_bytes())
    require(info["CFBundleExecutable"] == "Cra Framework" and info["CFBundleShortVersionString"] == tag,
            "Wrong Chromium version")
    with (folder / "Cra Framework").open("rb") as file, mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ) as code:
        require(code.find(b"Via Safe Storage\0") >= 0 and
                code.find(b"via-source:Via:" + revision.encode() + b"\0") >= 0, "Wrong engine identity")
    return parts, revision


def check_origin(app):
    # via_install exchanges Contents only. A quarantined bundle must retain the label on its root.
    require(b"com.apple.quarantine" not in run("/usr/bin/xattr", app).stdout.splitlines(),
            "Quarantined application. Use the normal macOS distribution workflow")


def layout(app):
    require(app.name == "Via.app" and app.is_dir() and app.resolve(strict=True) == app
            and str(app).isprintable(), "Expected an unlinked Via.app")
    check_origin(app)
    require(set(app.iterdir()) == {app / "Contents"}, "Unexpected application root")
    binaries = []
    for path in (app, *app.rglob("*")):
        require(path.name.isprintable(), "Invalid bundle path")
        meta = path.lstat()
        if stat.S_ISLNK(meta.st_mode):
            frameworks = app / "Contents/Frameworks"
            require(frameworks in path.parents and not Path(os.readlink(path)).is_absolute()
                    and frameworks in path.resolve(strict=True).parents, "Unsafe framework link")
            continue
        require(meta.st_uid in (0, os.getuid()) and not meta.st_mode & 0o6022, "Unsafe owner or permissions")
        if stat.S_ISDIR(meta.st_mode):
            continue
        require(stat.S_ISREG(meta.st_mode) and meta.st_nlink == 1, "Linked or special file")
        with path.open("rb") as f:
            magic = f.read(4).hex()
        if magic in ("cffaedfe", "feedfacf", "cefaedfe", "feedface", "cafebabe", "bebafeca", "cafebabf", "bfbafeca"):
            binaries.append(path)
    return binaries


def signer(app, distribution):
    # Apple's developer and distribution chains are different trust domains.
    intermediate, leaf = ("6", "13") if distribution else ("1", "2")
    purpose = (f'anchor apple generic and identifier "{APP_ID}" '
               f'and certificate 1[field.1.2.840.113635.100.6.2.{intermediate}] exists '
               f'and certificate leaf[field.1.2.840.113635.100.6.1.{leaf}] exists')
    run(SIGN, "--verify", "--deep", "--strict", "--all-architectures", "-R=" + purpose, app)
    if distribution:
        run(sys.executable, "-I", Path(__file__).with_name("via-release.py"), "verify", app)
    with tempfile.TemporaryDirectory() as temp:
        prefix = Path(temp) / "leaf"
        dr = run(SIGN, "-d", "-r-", "--extract-certificates=" + str(prefix), app).stdout
        require(dr.startswith(b"designated => "), "No designated requirement")
        return hashlib.sha256((Path(temp) / "leaf0").read_bytes()).digest(), dr


def entitlements(path, rights, distribution):
    require(isinstance(rights, dict) and not rights.get("com.apple.security.get-task-allow"), "Debug entitlement")
    if path == Path("MacOS/Via"):
        if distribution:
            return  # The release verifier checks the profile and its precise set of allowed keys.
        source = ROOT / "resources/Cra.entitlements"
    elif len(path.parts) > 3 and path.parent.name == "MacOS" and path.parents[2].name == path.name + ".app":
        source = run(ROOT / "scripts/helper-entitlements.sh", path.parents[2]).stdout.decode().strip()
    else:
        source = None
    expected = plistlib.loads(Path(source).read_bytes()) if source else {}
    require(rights == expected, "Unexpected application or helper entitlements")


def signatures(app, binaries, tag, distribution):
    permissions, hashes, teams = {}, {}, set()
    for path in binaries:
        name = str(path.relative_to(app / "Contents")).replace("/Versions/" + tag + "/", "/Versions/*/")
        arches = run("/usr/bin/lipo", "-archs", path).stdout.decode().split()
        require("arm64" in arches and set(arches) <= {"arm64", "x86_64"}, "Unexpected architecture")
        for arch in arches:
            result = run(SIGN, "-dvvv", "--arch", arch, "--entitlements", "-", "--xml", path)
            team = re.search(rb"(?m)^TeamIdentifier=([A-Z0-9]{10})$", result.stderr)
            digest = re.search(rb"(?m)^CandidateCDHashFull sha256=([a-f0-9]{64})$", result.stderr)
            flags = re.search(rb"(?m)^CodeDirectory .* flags=0x([a-f0-9]+)\(", result.stderr)
            require(team and digest and flags and int(flags[1], 16) & 0x10000, "Missing signature or hardened runtime")
            teams.add(team[1])
            rights = plistlib.loads(result.stdout) if result.stdout else {}
            entitlements(Path(name), rights, distribution)
            key = (name, arch)
            require(key not in hashes, "Duplicate executable")
            permissions[key] = plistlib.dumps(rights)
            hashes[key] = digest[1]
    require(len(teams) == 1 and ("MacOS/Via", "arm64") in hashes
            and ("Frameworks/Cra Framework.framework/Versions/*/Cra Framework", "arm64") in hashes,
            "Inconsistent signing teams or missing binary")
    return teams.pop(), permissions, hashes


def inspect_app(app):
    binaries = layout(app)
    contents = app / "Contents"
    v, number, distribution = manifest(plistlib.loads((contents / "Info.plist").read_bytes()))
    cert, dr = signer(app, distribution)
    chromium, revision = engine(contents)
    team, rights, hashes = signatures(app, binaries, show(chromium), distribution)
    return Build(v, number, chromium, revision, distribution, cert, dr, team, rights, hashes)


def compare(old, new, *, adopt=False):
    require(new.team == old.team, "Signing team changed")
    if adopt:
        require(not old.distribution and new.distribution and new.version > old.version,
                "Adoption requires a newer notarized Via and a local development installation")
    else:
        require(new.distribution == old.distribution, "Cannot change signing channel")
        require(new.certificate == old.certificate and new.requirement == old.requirement,
                "Signer or designated requirement changed")
    require(new.permissions == old.permissions, "Executable inventory or entitlements changed")
    require(new.number > old.number and new.version >= old.version, "Require a newer Via build")
    require(new.engine > old.engine or (new.engine == old.engine and new.revision == old.revision),
            "Chromium downgrade or inconsistent revision")


def require_idle():
    names = run("/bin/ps", "-axo", "comm=").stdout.decode(errors="replace").splitlines()
    root = str(via_install.BUILD / "Via.app/Contents") + "/"
    require(names and not any(n.startswith(root) or Path(n).name == "Via" for n in names),
            "Quit Via and its helpers before installing")


def verify_transition(app):
    # inspect_app already verified the notarization ticket. Also pin the Developer ID
    # selected for this one-time adoption, then ask this exact binary to verify its key.
    run(sys.executable, "-I", Path(__file__).with_name("via-release.py"), "signed", app)
    result = subprocess.run([app / "Contents/MacOS/Via", "--via-verify-storage"], cwd="/",
                            env={"PATH": "/usr/bin:/bin:/usr/sbin:/sbin"}, capture_output=True,
                            stdin=subprocess.DEVNULL, timeout=300)
    require(result.returncode == 0, "Existing storage could not be verified; original app retained")


def install(candidate, *, adopt=False, expected=None):
    parent = via_install.BUILD
    require(parent.resolve() == parent and parent.stat().st_uid == os.getuid()
            and not parent.stat().st_mode & 0o022, "Untrusted installation directory")
    with via_install.installation_lock():
        require_idle()
        current = parent / "Via.app"
        old, new = inspect_app(current), inspect_app(candidate)
        require(expected is None or (not adopt and old.distribution and new == expected),
                "Automatic update candidate changed or channel is ineligible")
        compare(old, new, adopt=adopt)
        stage = Path(tempfile.mkdtemp(prefix=".via-stage.", dir=parent))
        copy = stage / "Via.app"
        safe_to_clean = True
        try:
            run("/usr/bin/ditto", candidate, copy)
            require(inspect_app(copy) == new and inspect_app(current) == old, "Build changed during staging")
            require_idle()
            if adopt:
                verify_transition(copy)
                require(inspect_app(copy) == new and inspect_app(current) == old, "Build changed during verification")
                require_idle()
            safe_to_clean = False
            try:
                via_install.install(copy)
            except BaseException:
                # The shared installer rolls back a codesign failure. Preserve the stage if uncertain.
                safe_to_clean = inspect_app(current) == old
                raise
            try:
                require(inspect_app(current) == new, "Post-install verification failed")
            except BaseException:
                via_install.swap(current / "Contents", copy / "Contents")
                require(inspect_app(current) == old, "Rollback verification failed")
                safe_to_clean = True
                raise
            safe_to_clean = True
            return new
        finally:
            if safe_to_clean:
                shutil.rmtree(stage)


def serving(rows):
    active = []
    for item in rows:
        raw, fraction = item["version"], item["fraction"]
        require(item["name"].startswith(PREFIX + raw + "/releases/") and type(fraction) in (int, float)
                and 0 <= fraction <= 1 and item["serving"]["startTime"], "Invalid Chrome version record")
        if fraction and not item["serving"].get("endTime"):
            active.append((version(raw, 4), fraction))
    # Match the existing engine-security.py definition of a broad rollout.
    broad = [tag for tag, share in active if share >= 0.1]
    require(broad, "No broadly serving Chrome release")
    return max(broad), max(tag for tag, _ in active)


def stable():
    client = http.client.HTTPSConnection(CHROME, timeout=12)
    try:
        client.request("GET", "/v1/" + PREFIX + "all/releases?page_size=100&order_by=starttime%20desc")
        reply = client.getresponse()
        require(reply.status == 200, "Chrome VersionHistory unavailable")
        return serving(json.loads(reply.read(512 * 1024))["releases"])
    finally:
        client.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("inspect", help="Verify build/Via.app")
    commands.add_parser("stable", help="Also query the public Chrome mac_arm64 version history")
    for action in ("check", "install", "adopt"):
        commands.add_parser(action).add_argument("candidate", type=Path)
    args = parser.parse_args()
    if args.action in ("install", "adopt"):
        print("Installed and verified:", install(args.candidate.absolute(), adopt=args.action == "adopt").summary())
        return 0
    old = inspect_app(via_install.BUILD / "Via.app")
    print("Installed:", old.summary())
    if args.action == "check":
        candidate = inspect_app(args.candidate.absolute())
        compare(old, candidate)
        print("Eligible:", candidate.summary())
    elif args.action == "stable":
        broad, newest = stable()
        print("Chrome mac_arm64 stable, broad rollout:", show(broad), "newest serving:", show(newest))
        print("Version comparison only. Review security notices separately.")
        return 3 if old.engine < broad else 0
    return 0


if __name__ == "__main__":
    os.umask(0o077)
    try:
        sys.exit(main())
    except Refusal as e:
        sys.exit(f"Via update refused: {e}")
    except Exception:
        sys.exit("Via update stopped. Check the package, permissions and required tools.")
