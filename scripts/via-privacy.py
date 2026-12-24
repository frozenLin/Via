#!/usr/bin/env python3
"""Review staged files, commit messages and outgoing history without echoing private data."""
import hashlib
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout


NOREPLY = re.compile(r"[a-z0-9+-]+@users\.noreply\.github\.com", re.I)
EMAIL = re.compile(r"[\w.+%-]{1,64}@([\w.-]{1,250}\.[A-Za-z]{2,63})\b", re.ASCII)
SAMPLE = re.compile(r"(?:.*\.)?(?:example\.(?:com|net|org)|example|invalid|test|localhost)", re.I)
# Reviewed artwork and isolated demo only. Pin the tracked path and exact bytes.
REVIEWED_MEDIA = {
    "brand/via-demo.gif": "aaa1905137c8b1ddd052e91612896857ed878edffcd5d3d672048096715b6337",
    "brand/via-icons/via-aluminium.png": "5a7e27ea1066158aa5a13d12423067d1246e631bc03f9c5b14e52de95bba5849",
    "brand/via-icons/via-blue.png": "481914cd228b3c8e909fa2a99a96b0aa7dc5b2cf26a2cb2031c17b30182bc4a0",
    "brand/via-icons/via-mirror.png": "0e43e85c003db1417ada85bede9a36fad91e7fcbefd7462e06ef93a15eb2352c",
    "brand/via-icons/via-porcelain.png": "8a94bedf0e2276a491193f11218edd860b86e276031879c9ab43e52fd9479126",
}
BLOCKED = re.compile(
    r"(^|/)(?:\.?build|vendor|node_modules|DerivedData|xcuserdata|screenshots?|evidence|"
    r"ViaGoogle-[^/]*|ViaAvatar-[^/]*|LocalPreviews|User Data|\.ssh|\.aws|\.gnupg|\.env(?:\..*)?|\.envrc|\.netrc|\.DS_Store|"
    r"Login Data|Cookies|Local State|Web Data|History(?:-(?:journal|wal|shm))?|id_rsa|id_ed25519|"
    r"(?:Preferences|Secure Preferences)|extension-profiles\.json|Storable[^/]*\.json|company\.thebrowser\.Browser\.plist|\.via-arc-snapshot\.json|"
    r"\.arc-import-(?:rollback|staging)|arc-origins\.json|History Import|"
    r"(?:sidebar|windows|history|archive|settings|passwords|credentials|secrets|via-notes-[\w-]+)\.json)(?:\.bak)?(?:/|$)|"
    r"\.(?:app|xcarchive|dSYM|framework|keychain(?:-db)?)(?:/|$)|"
    r"\.(?:p8|p12|pem|pfx|key|cer|crt|mobileprovision|provisionprofile|keystore|kdbx|"
    r"db3?|sqlite3?|log|har|csv|dmg|pkg|zip|gz|tar|7z|pdf|png|heic|gif|webp|jpe?g|mov|mp4|"
    r"crash|ips|trace|pcap|mobileconfig|dylib|o)$", re.I)
RULES = {
    "personal path": r"(?i)(?<![\w.-])(?:/Users/|/home/|[a-z]:[/\\]Users[/\\])[\w.-]+",
    "signing identity": r"(?:Apple Development|Developer ID Application|Apple Distribution):\s*[\w-]+|"
                        r"\b(?:DEVELOPMENT_TEAM|TeamIdentifier|com\.apple\.developer\.team-identifier)"
                        r"[\s:=<>\"]+[A-Z0-9]{10}\b",
    "private key": r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----",
    "embedded credentials": r"(?i)\b(?:https?|ssh|postgres(?:ql)?|mysql)://[^/\s:@]+:[^/\s@]+@",
    "inline secret": r"""(?i)\b(?:api[_-]?key|access[_-]?token|password|client[_-]?secret)\s*["']?\s*[:=]\s*["'][\w/+.-]{12,}["']""",
    "embedded media": r"(?i)data:(?:image|video|audio)/[\w+.-]+;base64,[A-Za-z0-9+/]{64}",
}
RULES = {name: re.compile(pattern) for name, pattern in RULES.items()}


def inspect(value, location, sample=False):
    decoded = unquote(value)
    if sample:
        decoded = decoded.replace("/Users/" + "example/", "/tmp/")
        decoded = re.sub(r"https?://user:pass@(?=[a-z0-9.-]+\.test(?:[/?#\s\"']|$))", "https://", decoded)
    for match in EMAIL.finditer(decoded):
        if not (NOREPLY.fullmatch(match[0]) or SAMPLE.fullmatch(match[1])):
            yield f"{location} · email"
            break
    for name, pattern in RULES.items():
        if pattern.search(decoded):
            yield f"{location} · {name}"


def staged():
    for role in ("AUTHOR", "COMMITTER"):
        identity = git("var", f"GIT_{role}_IDENT").decode().strip()
        match = re.fullmatch(r"(.+) <([^<>]+)> \d+ [+-]\d{4}", identity)
        if not match or not NOREPLY.fullmatch(match[2]) or "@" in match[1]:
            yield f"Git {role} · use GitHub's noreply address and a public alias"

    yield from changed()


def changed(parent=None, head=None):
    # A merge is checked against its first parent. Incoming commits get their own checks too.
    target = [parent, head] if head else ["--cached"]
    diff = ["diff", *target, "--no-renames", "--no-ext-diff", "--no-textconv", "--diff-filter=ACMRT"]
    names = git(*diff, "--name-only", "-z").split(b"\0")
    for index, raw in enumerate(filter(None, names), 1):
        path = raw.decode()
        tag = f"outgoing file {index}" if head else f"staged file {index}"
        yield from inspect(path, tag)
        if (BLOCKED.search(path) and path not in REVIEWED_MEDIA) or not path.isprintable():
            yield f"{tag} · private data, media or build output"
            continue
        spec = ":(literal)" + path
        record = git("ls-tree", "-z", head, "--", spec) if head else git("ls-files", "-s", "-z", "--", spec)
        if not record.startswith((b"100644 ", b"100755 ")):
            yield f"{tag} · non-regular file"
            continue
        oid = record.split(b"\t", 1)[0].split()[2 if head else 1].decode()
        if int(git("cat-file", "-s", oid)) > 4 * 1024 * 1024:
            yield f"{tag} · oversized file"
            continue
        data = git("cat-file", "blob", oid)
        if path in REVIEWED_MEDIA:
            if not record.startswith(b"100644 ") or hashlib.sha256(data).hexdigest() != REVIEWED_MEDIA[path]:
                yield f"{tag} · unreviewed media"
            continue
        try:
            data.decode()
        except UnicodeDecodeError:
            yield f"{tag} · binary data"
            continue
        if b"\0" in data or data.startswith(b"version https://git-lfs.github.com/spec/"):
            yield f"{tag} · binary data or LFS pointer"
            continue
        # Existing upstream fixtures may contain sample addresses. Inspect changed lines only.
        line = None
        sample = "Tests" in path.split("/")
        for row in git(*diff, "--text", "--no-color", "-U0", "--", spec).decode(errors="replace").split("\n"):
            hunk = re.match(r"^@@ -[\d,]+ \+(\d+)", row)
            if hunk:
                line = int(hunk[1])
            elif line is not None and row.startswith("+"):
                yield from inspect(row[1:], f"{tag} line {line}", sample)
                line += 1


def leaks(mode, *args, data=b""):
    scanner = shutil.which(os.environ.get("GITLEAKS_BIN", "gitleaks"))
    if not scanner:
        yield "Gitleaks unavailable. Install it locally or set GITLEAKS_BIN."
        return
    env = {k: v for k, v in os.environ.items() if not k.startswith("GITLEAKS_")}
    env["GITLEAKS_CONFIG_TOML"] = "[extend]\nuseDefault = true"
    result = subprocess.run([scanner, mode, "--redact=100", "--gitleaks-ignore-path=/dev/null",
                             "--no-banner", "--ignore-gitleaks-allow", "--exit-code=13", *args],
                            input=data, env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
    if result.returncode:
        yield "Gitleaks flagged content" if result.returncode == 13 else "Gitleaks could not complete"


def message(data):
    yield from inspect(data.decode(), "commit message")
    yield from leaks("stdin", data=data)


def outgoing(remote):
    for update in sys.stdin:
        _, head, ref, base = update.split()
        if not all(re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", oid) for oid in (base, head)):
            raise ValueError()
        if not int(head, 16):
            continue
        yield from inspect(ref, "remote ref")
        revisions = [head]
        if int(base, 16):
            revisions.append("^" + base)
        elif re.fullmatch(r"[\w.-]+", remote):
            revisions.extend(["--not", "--remotes=" + remote])
        for row in git("rev-list", "--parents", *revisions).decode().splitlines():
            oid, *parents = row.split()
            parent = parents[0] if parents else git("hash-object", "-t", "tree", os.devnull).strip().decode()
            yield from changed(parent, oid)
            author, committer, body = git("show", "-s", "--format=%an <%ae>%x00%cn <%ce>%x00%B", oid).split(b"\0", 2)
            for identity in (author, committer):
                match = re.fullmatch(r"([^@<>]+) <([^<>]+)>", identity.decode())
                if not match or not NOREPLY.fullmatch(match[2]):
                    yield "outgoing commit · review author and committer"
                else:
                    yield from inspect(match[1], "outgoing alias")
            yield from message(body)
        yield from leaks("git", "--log-opts=" + " ".join(revisions), ".")


def main():
    os.chdir(os.fsdecode(git("rev-parse", "--show-toplevel").rstrip(b"\n")))
    if len(sys.argv) == 1:
        findings = [*staged(), *leaks("git", "--pre-commit", "--staged", ".")]
    elif len(sys.argv) == 3 and sys.argv[1] == "--message":
        findings = list(message(Path(sys.argv[2]).read_bytes()))
    elif len(sys.argv) == 3 and sys.argv[1] == "--push":
        findings = list(outgoing(sys.argv[2]))
    else:
        raise ValueError()
    if findings:
        for problem in findings[:20]:
            print("Via ·", problem, file=sys.stderr)
        print("Git operation blocked. Review changes locally.", file=sys.stderr)
        return 1
    print("Via · privacy checks passed")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.SubprocessError):
        sys.exit("Via · privacy check incomplete. Git operation blocked.")
