"""Product labels must not change crash terminology, offsets, aliases or translated context."""
from pathlib import Path
import runpy
import struct
import unittest

module = runpy.run_path(str(Path(__file__).with_name("via-browser-brand.py")))
localized = module["localized"]


def pack(*strings):
    header = struct.pack("<IB3xHH", 5, 1, len(strings), 1)
    offset = len(header) + 6 * (len(strings) + 1) + 4
    for idx, text in enumerate(strings, 1):
        header += struct.pack("<HI", idx, offset)
        offset += len(text)
    return header + struct.pack("<HIHH", 0, offset, 10, 0) + b"".join(strings)


class Branding(unittest.TestCase):
    def test_independent_entries(self):
        original = pack(b"Cra", b"Crash", "使用Cra上网".encode(), b"About &Cra", b"Crayon", b"myCra")
        via = pack(b"Via", b"Crash", "使用Via上网".encode(), b"About &Via", b"Crayon", b"myCra")
        self.assertEqual(localized(original), via)
        self.assertEqual(localized(via), via)

    def test_download_warning(self):
        self.assertEqual(localized(pack(b"Warning$1Cra can check")), pack(b"Warning$1Via can check"))

    def test_rejects_unknown_and_damaged_packs(self):
        raw = pack(b"Cra")
        for data in [bytes(12), raw[:-1], raw + b"extra"]:
            with self.assertRaises(ValueError):
                localized(data)


if __name__ == "__main__":
    unittest.main()
