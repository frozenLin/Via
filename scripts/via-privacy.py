#!/usr/bin/env python3
"""Local pre-commit guard. Never print staged bytes, filenames, or Git identities."""
import os
import re
import shutil
import subprocess
import sys
from urllib.parse import unquote


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout


NOREPLY = re.compile(r"[a-z0-9+-]+@users\.noreply\.github\.com", re.I)
EMAIL = re.compile(r"[\w.+%-]{1,64}@([\w.-]{1,250}\.[A-Za-z]{2,63})\b", re.ASCII)
SAMPLE = re.compile(r"(?:.*\.)?(?:example\.(?:com|net|org)|example|invalid|test|localhost)", re.I)
BLOCKED = re.compile(
    r"(^|/)(?:\.?build|vendor|node_modules|DerivedData|xcuserdata|screenshots?|evidence|"
    r"LocalPreviews|User Data|\.ssh|\.aws|\.gnupg|\.env(?:\..*)?|\.envrc|\.netrc|\.DS_Store|"
    r"Login Data|Cookies|Local State|Web Data|History|id_rsa|id_ed25519|"
    r"(?:sidebar|windows|history|archive|settings|passwords|credentials|secrets)\.json)(?:/|$)|"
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

    # Use one-based ordinals in the same order as git diff --cached --name-only.
    diff = ["diff", "--cached", "--no-renames", "--no-ext-diff", "--no-textconv", "--diff-filter=ACMRT"]
    names = git(*diff, "--name-only", "-z").split(b"\0")
    for index, raw in enumerate(filter(None, names), 1):
        path = raw.decode()
        tag = f"staged file {index}"
        yield from inspect(path, tag)
        if BLOCKED.search(path) or not path.isprintable():
            yield f"{tag} · private data, media or build output"
            continue
        spec = ":(literal)" + path
        record = git("ls-files", "-s", "-z", "--", spec)
        if not record.startswith((b"100644 ", b"100755 ")):
            yield f"{tag} · non-regular file"
            continue
        oid = record.split(b" ", 2)[1].decode()
        if int(git("cat-file", "-s", oid)) > 4 * 1024 * 1024:
            yield f"{tag} · oversized file"
            continue
        data = git("cat-file", "blob", oid)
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


def main():
    os.chdir(os.fsdecode(git("rev-parse", "--show-toplevel").rstrip(b"\n")))
    findings = list(staged())
    scanner = shutil.which(os.environ.get("GITLEAKS_BIN", "gitleaks"))
    if not scanner:
        findings.append("Gitleaks unavailable. Install it locally or set GITLEAKS_BIN.")
    else:
        env = {k: v for k, v in os.environ.items() if not k.startswith("GITLEAKS_")}
        env["GITLEAKS_CONFIG_TOML"] = "[extend]\nuseDefault = true"
        result = subprocess.run([scanner, "git", "--pre-commit", "--staged", "--redact=100",
                                 "--gitleaks-ignore-path=/dev/null",
                                 "--no-banner", "--ignore-gitleaks-allow", "--exit-code=13", "."],
                                env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=90)
        if result.returncode:
            findings.append("Gitleaks flagged staged changes" if result.returncode == 13
                            else "Gitleaks could not complete")
    if findings:
        for problem in findings[:20]:
            print("Via ·", problem, file=sys.stderr)
        print("Commit blocked. Review the index locally.", file=sys.stderr)
        return 1
    print("Via · staged privacy checks passed")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.SubprocessError):
        sys.exit("Via · privacy check incomplete. Commit blocked.")
