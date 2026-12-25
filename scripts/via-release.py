#!/usr/bin/env python3
"""Via Developer ID distribution. Only notarize --submit-to-apple uploads an archive."""
import argparse
import datetime
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_install import BUILD, check_stage

ROOT = BUILD.parent
BUNDLE = "com.leyontech.via"
BROWSER = "com.apple.developer.web-browser.public-key-credential"
TEAM = "com.apple.developer.team-identifier"
APP_ID = "com.apple.application-identifier"
GROUPS = ("webauthn", "webauthn-uvk", "unexportable-keys", "secure-payment-confirmation")
URLS = [{"CFBundleTypeRole": "Viewer", "CFBundleURLName": "Web site URL",
         "CFBundleURLSchemes": ["http", "https"]}]
DEVELOPER_ID = ("anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists "
                "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists")


def document(name, types):
    # Launch Services uses UTIs. Via uses the narrower extension list for local open events.
    return {"CFBundleTypeName": name, "CFBundleTypeRole": "Viewer", "LSHandlerRank": "Alternate",
            "CFBundleTypeExtensions": " ".join(types).split(), "LSItemContentTypes": list(types.values())}


DOCUMENTS = [
    document("HTML", {"html htm shtml shtm": "public.html"}),
    document("PDF", {"pdf": "com.adobe.pdf"}),
    document("Markdown", {"md markdown": "net.daringfireball.markdown"}),
    document("CSV", {"csv": "public.comma-separated-values-text"}),
    document("Office", {
        "doc": "com.microsoft.word.doc", "docx": "org.openxmlformats.wordprocessingml.document",
        "xls": "com.microsoft.excel.xls", "xlsx": "org.openxmlformats.spreadsheetml.sheet",
        "ppt": "com.microsoft.powerpoint.ppt", "pptx": "org.openxmlformats.presentationml.presentation",
    }),
    document("Images", {
        "png": "public.png", "jpg jpeg jpe": "public.jpeg", "gif": "com.compuserve.gif",
        "bmp dib": "com.microsoft.bmp", "tiff tif": "public.tiff", "webp": "org.webmproject.webp",
        "heic": "public.heic", "heif hif": "public.heif", "avif": "public.avif",
    }),
    document("Videos", {
        "mov qt": "com.apple.quicktime-movie", "mp4 mpg4": "public.mpeg-4", "m4v": "com.apple.m4v-video",
        "webm": "org.webmproject.webm", "avi vfw": "public.avi", "mpg mpeg mpe m75 m15": "public.mpeg",
    }),
]


class Refusal(Exception):
    pass


def require(ok, text):
    if not ok:
        raise Refusal(text)


def tool(*args, data=None, details=False):
    # Keep Apple account, profile, path and service diagnostics off stdout and out of CI logs.
    result = subprocess.run(args, input=data, capture_output=True, cwd=ROOT, env={**os.environ, "LC_ALL": "C"})
    require(result.returncode == 0, Path(args[0]).name + " failed. Check local signing and tool configuration.")
    return result.stderr if details else result.stdout


def fingerprint(cert):
    return hashlib.sha256(cert).hexdigest().upper()


def identity():
    output = tool("/usr/bin/security", "find-identity", "-v", "-p", "codesigning").decode()
    valid = dict(re.findall(r'^\s*\d+\)\s+([A-Fa-f0-9]{40}) "Developer ID Application: .+ \(([A-Z0-9]{10})\)"\s*$',
                            output, re.M))
    require(valid, "No valid Developer ID Application signing identity. Apple Development cannot be substituted.")
    selected = os.environ.get("VIA_SIGN_IDENTITY", "").upper()
    require(selected in valid, "Set VIA_SIGN_IDENTITY to the selected Developer ID Application fingerprint.")
    # Keep the short macOS selector for codesign only. Match the signed leaf and
    # provisioning profile against the SHA-256 of the selected public certificate.
    certificates = tool("/usr/bin/security", "find-certificate", "-a", "-Z", "-p",
                        "-c", "Developer ID Application:").decode()
    pairs = re.findall(r"^SHA-256 hash: ([A-Fa-f0-9]{64})\nSHA-1 hash: ([A-Fa-f0-9]{40})$",
                       certificates, re.M)
    matches = {digest.upper() for digest, selector in pairs if selector.upper() == selected}
    require(len(matches) == 1, "Could not uniquely resolve the selected Developer ID certificate.")
    return matches.pop(), valid[selected]


def claims(profile, team, signer):
    # Apple's profile payload is a diagnostic preflight. macOS checks the actual authorization at distribution.
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    require(profile.get("ProvisionsAllDevices") is True and not profile.get("ProvisionedDevices")
            and "OSX" in profile.get("Platform", []), "Expected a macOS Developer ID profile.")
    require(profile["CreationDate"] <= now < profile["ExpirationDate"], "Provisioning profile is not current.")
    allowed = profile["Entitlements"]
    app = team + "." + BUNDLE
    require(profile.get("TeamIdentifier") == [team] and allowed.get(TEAM) == team and allowed.get(APP_ID) == app,
            "Provisioning profile must match the selected team and exact Via App ID.")
    require(any(fingerprint(cert) == signer for cert in profile["DeveloperCertificates"]),
            "The selected signing certificate is absent from the profile.")
    require(allowed.get(BROWSER) is True and not allowed.get("get-task-allow")
            and not allowed.get("com.apple.security.get-task-allow"), "Missing browser Passkeys grant or debug profile.")
    groups = [app + "." + key for key in GROUPS]
    granted = allowed.get("keychain-access-groups", [])
    require(isinstance(granted, list) and (team + ".*" in granted or set(groups).issubset(granted)),
            "Missing Chromium keychain access groups.")
    return {APP_ID: app, TEAM: team, BROWSER: True, "keychain-access-groups": groups}


def entitlements(profile, team, signer):
    ent = plistlib.loads((ROOT / "resources/Cra.entitlements").read_bytes())
    if profile is not None:
        decoded = plistlib.loads(tool("/usr/bin/security", "cms", "-D", data=profile))
        ent.update(claims(decoded, team, signer))
    return ent


def signature(path):
    return tool("/usr/bin/codesign", "-dvv", path, details=True).decode()


def team_id(output):
    team = re.search(r"^TeamIdentifier=([A-Z0-9]{10})$", output, re.M)
    require(team, "Missing Apple team.")
    return team[1]


def preflight():
    for program in ("notarytool", "stapler"):
        tool("/usr/bin/xcrun", "--find", program)
    signer, team = identity()
    installed = BUILD / "Via.app"
    if installed.exists():
        require(team_id(signature(installed)) == team, "Signing team differs from the existing Via installation.")
    profile = None
    if "VIA_PASSKEYS_PROFILE" in os.environ:
        path = Path(os.environ["VIA_PASSKEYS_PROFILE"])
        require(path.is_absolute() and path.resolve() == path and ROOT not in path.parents
                and path.is_file() and 0 < path.stat().st_size <= 4 * 1024 * 1024,
                "Use an absolute, unlinked profile outside the repository.")
        profile = path.read_bytes()
    return profile, entitlements(profile, team, signer)


def prepare(app):
    check_stage(app)
    require(app.name == "Via.app", "Only a staged Via build can be distributed.")
    profile, ent = preflight()
    info = app / "Contents/Info.plist"
    require(info.resolve() == info, "Linked application metadata.")
    entry = plistlib.loads(info.read_bytes())
    require(entry["CFBundleIdentifier"] == BUNDLE and entry["ViaEngineMode"] == "source",
            "Distribution requires a Via source build.")
    entry.update(ViaDistribution=True, CFBundleURLTypes=URLS, CFBundleDocumentTypes=DOCUMENTS)
    verify_metadata(entry)
    info.write_bytes(plistlib.dumps(entry))
    if profile is not None:
        with (app / "Contents/embedded.provisionprofile").open("xb") as file:
            file.write(profile)
    with (app.parent / "Via.entitlements").open("xb") as file:
        plistlib.dump(ent, file)


def verify_metadata(info):
    require(info.get("CFBundleIdentifier") == BUNDLE and info.get("CFBundleExecutable") == "Via"
            and info.get("ViaEngineMode") == "source" and info.get("ViaDistribution") is True
            and info.get("CFBundleURLTypes") == URLS and not info.get("NSAppleScriptEnabled")
            and "UTExportedTypeDeclarations" not in info and "UTImportedTypeDeclarations" not in info
            and not any(key.startswith("SU") for key in info), "Unexpected distribution metadata.")
    # The updater verifies both sides of the swap. Releases through 0.10.1 (13) had no file handlers.
    number = info.get("CFBundleVersion")
    require(isinstance(number, str) and re.fullmatch(r"[1-9][0-9]{0,8}", number), "Invalid build number.")
    require(info.get("CFBundleDocumentTypes") == DOCUMENTS if int(number) >= 14 else "CFBundleDocumentTypes" not in info,
            "Unexpected Via document handlers.")


def verify(app, ticket):
    require(app.name == "Via.app" and app.is_dir() and app.resolve() == app, "Expected a standalone Via.app.")
    tool("/usr/bin/codesign", "--verify", "--deep", "--strict", "--all-architectures",
         '-R=identifier "' + BUNDLE + '"', app)
    contents = app / "Contents"
    verify_metadata(plistlib.loads((contents / "Info.plist").read_bytes()))
    receipt = json.loads((contents / "Resources/engine-source").read_bytes())
    require(receipt.get("mode") == "source" and receipt.get("product") == "Via"
            and receipt.get("arch") == "arm64", "Wrong engine build record.")
    team = team_id(signature(app))
    with tempfile.TemporaryDirectory() as tmp:
        prefix = Path(tmp) / "leaf"
        tool("/usr/bin/codesign", "-d", "--extract-certificates=" + str(prefix), app)
        signer = fingerprint((Path(tmp) / "leaf0").read_bytes())
    if not ticket:
        require(identity() == (signer, team), "Unexpected distribution signer.")
    profile = contents / "embedded.provisionprofile"
    expected = entitlements(profile.read_bytes() if profile.is_file() else None, team, signer)
    signed = plistlib.loads(tool("/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", app))
    require(signed == expected, "Unexpected Via entitlements.")
    binaries = tool("scripts/macho-files.sh", app).decode().rstrip("\0").split("\0")
    require(str(contents / "MacOS/Via") in binaries, "No signed main executable.")
    requirement = DEVELOPER_ID + ' and certificate leaf[subject.OU] = "' + team + '"'
    for binary in binaries:
        tool("/usr/bin/codesign", "--verify", "--strict", "--all-architectures", "-R=" + requirement, binary)
        details = signature(binary)
        require("(runtime)" in details and "Timestamp=" in details,
                "All executables require Hardened Runtime and a secure timestamp.")
        raw = tool("/usr/bin/codesign", "-d", "--entitlements", "-", "--xml", binary)
        rights = plistlib.loads(raw) if raw else {}
        require(not rights.get("com.apple.security.get-task-allow") and not rights.get("get-task-allow"),
                "A nested executable permits debugging.")
    tool("scripts/check-hardened-runtime.sh", app)
    tool("scripts/check-load-paths.sh", app)
    if ticket:
        tool("/usr/bin/xcrun", "stapler", "validate", app)
        tool("/usr/bin/syspolicy_check", "distribution", app)


def notarize(app, submit):
    check_stage(app)
    profile = os.environ.get("VIA_NOTARY_PROFILE", "")
    require(profile.strip() and not profile.startswith("-"), "Supply a Keychain profile in VIA_NOTARY_PROFILE.")
    verify(app, ticket=False)
    final = app.parent / "Via-notarized.zip"
    require(not final.exists() and not final.is_symlink(), "A release archive already exists.")
    if not submit:
        return
    with tempfile.TemporaryDirectory(dir=app.parent) as tmp:
        archive = Path(tmp) / "Via.zip"
        # Publish only sealed files and the stapled ticket, without machine-local metadata.
        zip_app = ("/usr/bin/ditto", "-c", "-k", "--norsrc", "--noextattr", "--noacl", "--keepParent", app, archive)
        tool(*zip_app)
        status = json.loads(tool("/usr/bin/xcrun", "notarytool", "submit", archive, "--keychain-profile", profile,
                                 "--wait", "--output-format", "json"))
        require(status.get("status") == "Accepted", "Notarization not accepted. Check the account's notary history.")
        tool("/usr/bin/xcrun", "stapler", "staple", app)
        verify(app, ticket=True)
        archive.unlink()
        tool(*zip_app)
        os.link(archive, final)


def main():
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("action", choices=("preflight", "prepare", "signed", "notarize", "verify"))
    parser.add_argument("app", nargs="?", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--submit-to-apple", action="store_true")
    mode.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    require((args.submit_to_apple or args.dry_run) == (args.action == "notarize"),
            "Only notarize requires --dry-run or --submit-to-apple.")
    if args.action == "preflight":
        require(not args.app, "Preflight takes no other arguments.")
        profile, _ = preflight()
        print("Developer ID and tools available. Passkeys profile:", "checked" if profile else "not selected")
        return
    require(args.app is not None, "Specify an app.")
    app = args.app.absolute()
    if args.action == "prepare":
        prepare(app)
    elif args.action == "notarize":
        notarize(app, submit=args.submit_to_apple)
        if args.dry_run:
            print("Local checks passed. No upload. Credentials and acceptance are unverified.")
            return
    else:
        verify(app, ticket=args.action == "verify")
    print("Via release:", args.action, "passed")


if __name__ == "__main__":
    try:
        main()
    except Refusal as error:
        sys.exit("Via release: " + str(error))
    except Exception:
        sys.exit("Via release: invalid input or verification failed. No distribution approval.")
