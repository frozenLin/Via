"""Give Chromium's localized product labels the Via name in an unsigned staging copy."""
from pathlib import Path
import re
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_install import check_stage

# Chromium v5 UTF-8 data packs contain a resource table, an end sentinel, aliases and the text.
# Both names are three bytes. Preserve the indices, aliases and every non-text resource.
HEADER = struct.Struct("<IB3xHH")
ENTRY = struct.Struct("<HI")
PRODUCT = re.compile(rb"(?:(?<![a-zA-Z0-9_])|(?<=\$[0-9]))Cra(?![a-zA-Z0-9_])")


def localized(data):
    version, encoding, count, aliases = HEADER.unpack_from(data)
    if (version, encoding) != (5, 1):
        raise ValueError("Expected a v5 UTF-8 locale pack")
    payload = HEADER.size + (count + 1) * ENTRY.size + aliases * 4
    offsets = [ENTRY.unpack_from(data, HEADER.size + i * ENTRY.size)[1] for i in range(count + 1)]
    if offsets[0] != payload or offsets[-1] != len(data):
        raise ValueError("Invalid locale pack size")
    result = bytearray(data)
    for start, end in zip(offsets, offsets[1:]):
        if start > end:
            raise ValueError("Invalid locale offsets")
        if data.find(b"Cra", start, end) != -1:
            result[start:end] = PRODUCT.sub(b"Via", data[start:end])
    return result


def brand(app):
    check_stage(app)
    framework = app / "Contents/Frameworks/Cra Framework.framework"
    resources = (framework / "Resources").resolve(strict=True)
    if framework not in resources.parents or (app / "Contents/_CodeSignature").exists():
        raise ValueError("Expected an unsigned Via staging copy")
    packs = sorted(resources.glob("*.lproj/locale.pak"))
    if not {"en.lproj", "zh_CN.lproj", "zh_TW.lproj"} <= {path.parent.name for path in packs}:
        raise ValueError("Missing required locales")
    for path in packs:
        if path.resolve() != path or path.stat().st_nlink != 1:
            raise ValueError("Expected a private copy of each locale")
        path.write_bytes(localized(path.read_bytes()))
    print(f"Via browser labels prepared in {len(packs)} locale packs")


if __name__ == "__main__":
    brand(Path(sys.argv[1]))
