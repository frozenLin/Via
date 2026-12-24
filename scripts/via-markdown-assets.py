#!/usr/bin/env python3
"""Package pinned browser distributions without executing package code or shipping npm."""
import base64
import hashlib
import io
from pathlib import Path
import re
import sys
import tarfile
import tempfile
import urllib.request

CACHE = Path(__file__).resolve().parents[1] / ".build/via-markdown"
RELEASES = {
    "katex": ("0.19.1", "jG8uKntjSEcm2EpQOh0XturpPuuC9r3Sq5HLHdsFdWZT27E672SF19QEi+of0/YeOy15lDgRhKvr5614uRrEfA=="),
    "mermaid": ("13.0.0", "0Uk8PJOpT+swi1Pl+tuja0rpeBFNpC8KXNQwFqyBvggxR3ywmM6fA4JJDSJCTjFvPHSjlly7dsuedjHZR4GGIQ=="),
}


def package(name):
    version, checksum = RELEASES[name]
    cache = CACHE / f"{name}-{version}.tgz"
    if cache.exists():
        data = cache.read_bytes()
    else:
        with urllib.request.urlopen(f"https://registry.npmjs.org/{name}/-/{cache.name}", timeout=60) as response:
            data = response.read(16 * 1024 * 1024)
    if hashlib.sha512(data).digest() != base64.b64decode(checksum):
        raise SystemExit(f"Unexpected {name} package. Check the download and pinned integrity.")
    if not cache.exists():
        with tempfile.NamedTemporaryFile(dir=CACHE, delete=False) as tmp:
            tmp.write(data)
        Path(tmp.name).replace(cache)
    return tarfile.open(fileobj=io.BytesIO(data), mode="r:gz")


def build(target):
    CACHE.mkdir(parents=True, exist_ok=True)
    for name in RELEASES:
        with package(name) as archive:
            def read(path):
                item = archive.getmember("package/" + path)
                if not item.isfile():
                    raise ValueError("Unexpected package member")
                return archive.extractfile(item).read()

            script = name + ".min.js"
            (target / script).write_bytes(read("dist/" + script))
            (target / ("LICENSE-" + name)).write_bytes(read("LICENSE"))
            if name == "mermaid":
                (target / "NOTICE-mermaid").write_bytes(read("THIRD_PARTY_NOTICES"))
                continue

            def font(match):
                encoded = base64.b64encode(read("dist/" + match[1])).decode("ascii")
                return 'src:url(data:font/woff2;base64,' + encoded + ') format("woff2")'

            css = read("dist/katex.min.css").decode()
            css, n = re.subn(r"src:url\((fonts/[\w-]+\.woff2)\)[^}]+", font, css)
            if not n or "url(fonts/" in css:
                raise ValueError("Unexpected KaTeX font layout")
            (target / "katex.min.css").write_text(css, encoding="utf8")


if __name__ == "__main__":
    build(Path(sys.argv[1]))
