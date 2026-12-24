"""Private release installer. Loaded by the integrity-checked security job only."""
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import resource
import shutil
import stat
import subprocess
import tempfile
import zipfile

import via_update as policy

LIMIT = 1024 ** 3


def require(condition):
    if not condition:
        raise ValueError("Update rejected")


def download(path, tag, digest, size):
    gh = shutil.which("gh", path="/opt/homebrew/bin:/usr/local/bin")
    require(gh and type(size) is int and 0 < size <= LIMIT and re.fullmatch("[0-9a-f]{64}", digest))
    with path.open("xb") as output:
        subprocess.run([gh, "release", "download", tag, "--repo", "github.com/frozenLin/Via",
                        "--pattern", "Via-notarized.zip", "--output", "-"],
                       stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.DEVNULL,
                       cwd="/", timeout=600, check=True,
                       preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_FSIZE, (size, size)))
    require(path.stat().st_size == size)
    hasher = hashlib.sha256()
    with path.open("rb") as data:
        for chunk in iter(lambda: data.read(1024 * 1024), b""):
            hasher.update(chunk)
    require(hasher.hexdigest() == digest)


def unpack(path):
    # Keep the verifier's input private. Never extract through a link or let
    # archive paths select a destination outside this single bundle.
    links = []
    app = path.parent / "Via.app"
    with zipfile.ZipFile(path) as archive:
        files = archive.infolist()
        require(0 < len(files) <= 50000 and sum(i.file_size for i in files) <= 3 * LIMIT)
        for item in files:
            name = item.filename
            parts = PurePosixPath(name).parts
            require(parts and parts[0] == "Via.app" and ".." not in parts and name.isprintable()
                    and "\\" not in name and ":" not in name and name == item.orig_filename)
            # ditto may add AppleDouble metadata. Never restore attributes
            # from the network. The bundle and its ticket must verify as-is.
            if parts[-1].startswith("._"):
                with archive.open(item) as metadata:
                    require(metadata.read(4) == bytes.fromhex("00051607"))
                continue
            dest = path.parent.joinpath(*parts)
            mode = item.external_attr >> 16
            if item.is_dir():
                require(stat.S_ISDIR(mode))
                dest.mkdir(mode=0o700, parents=True, exist_ok=True)
                continue
            dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            if stat.S_ISLNK(mode):
                require(parts[:3] == ("Via.app", "Contents", "Frameworks") and 0 < item.file_size <= 4096)
                target = archive.read(item).decode()
                require(target.isprintable() and not target.startswith("/") and ".." not in PurePosixPath(target).parts)
                links.append((dest, target))
                continue
            require(stat.S_ISREG(mode) and not mode & 0o6000)
            with archive.open(item) as src, dest.open("xb") as out:
                shutil.copyfileobj(src, out, 1024 * 1024)
            dest.chmod(0o700 if mode & 0o111 else 0o600)
    for dest, target in links:
        dest.symlink_to(target)
    for dest, _ in links:
        require(app / "Contents/Frameworks" in dest.resolve(strict=True).parents)
    return app


def apply(version, tag, digest, size):
    require(len(version) == 3 and all(type(v) is int and 0 <= v < 10**9 for v in version)
            and tag == "v" + policy.show(version))
    live = policy.via_install.BUILD / "Via.app"
    old = policy.inspect_app(live)
    require(old.distribution)
    if old.version >= version:
        return "unchanged"
    try:
        policy.require_idle()
    except policy.Refusal:
        return "busy"
    with tempfile.TemporaryDirectory(prefix=".via-download.", dir=live.parent) as folder:
        path = Path(folder) / "Via.zip"
        download(path, tag, digest, size)
        app = unpack(path)
        new = policy.inspect_app(app)
        require(new.version == version)
        policy.compare(old, new)
        # Re-verify both bundles and the staged copy under the installation
        # lock, including a second idle check immediately before the swap.
        policy.install(app, expected=new)
    return "installed"
