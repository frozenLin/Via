#!/usr/bin/env python3
"""Select the product's Keychain service while packaging a pinned, open-source framework.
Only the private app build copy is targeted. Never run on installed browsers or the vendor cache.
"""
from pathlib import Path
import hashlib, sys

services = {"Via": b"Via Safe Storage\0", "ViaTest": b"VQA Safe Storage\0"}
original = b"Cra Safe Storage\0"
engine = "159.0.8154.113"
expected = "26b2ad9d6ce951602e0778b0f47652b95f04d05c105b47af3437db98b0660a65"

def brand(product):
    root = Path(__file__).resolve().parents[1]
    target = services[product]
    relative = Path("Cra Framework.framework/Versions") / engine / "Cra Framework"
    source = root / "vendor/engine" / relative
    output = root / "build" / (product + ".app") / "Contents/Frameworks" / relative
    if output.resolve() != output or output.samefile(source):
        raise SystemExit("Expected a separate build copy")
    data = output.read_bytes()
    if hashlib.sha256(data).hexdigest() != expected or data.count(original) != 1 or target in data:
        raise SystemExit("Unrecognized engine. Review source, release and branding before updating.")
    if len(target) != len(original):
        raise SystemExit("Invalid product identifier")
    offset = data.index(original)
    with output.open("r+b") as handle:
        handle.seek(offset)
        handle.write(target)
    if output.read_bytes() != data.replace(original, target):
        raise SystemExit("Unexpected packaging change")
    print(product, "Keychain branding verified before signing")

if __name__ == "__main__":
    brand(sys.argv[1])
