"""Promote a verified Via staging bundle without deleting a working build on failure."""
import ctypes
from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import plistlib
import subprocess
import sys

BUILD = Path(__file__).resolve().parents[1] / "build"


def check_stage(app):
    if (app.name not in ("Via.app", "ViaTest.app") or app.parent.parent != BUILD
            or not app.parent.name.startswith(".via-stage.") or app.resolve() != app):
        raise ValueError("expected Via's private staging bundle")


@contextmanager
def installation_lock():
    fd = os.open(BUILD, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield
    finally:
        os.close(fd)


def swap(a, b):
    # Darwin sys/stdio.h, RENAME_SWAP. Preserve the installed bundle's directory inode.
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    if rename(os.fsencode(a), os.fsencode(b), 0x00000002):
        raise OSError(ctypes.get_errno(), "could not exchange Via bundles")


def install(app):
    check_stage(app)
    final = BUILD / app.name
    previous = final.is_dir()
    for path in (final / "Contents", app / "Contents"):
        if path.resolve() != path:
            raise ValueError("linked application directory")
    if previous:
        swap(app / "Contents", final / "Contents")
    else:
        app.rename(final)
    try:
        subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", final], check=True)
    except BaseException:
        if previous:
            swap(app / "Contents", final / "Contents")
        else:
            final.rename(app)
        raise


def install_development(app):
    # dev.sh --bundle must never change a release channel, even if an
    # adoption finished while the development build was compiling.
    check_stage(app)
    with installation_lock():
        live = BUILD / app.name
        for bundle in ([app, live] if live.exists() else [app]):
            info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
            if info.get("ViaDistribution", False) is not False:
                raise ValueError("Use --stage and the verified Via updater for a distribution build")
        install(app)


if __name__ == "__main__":
    install_development(Path(sys.argv[1]))
