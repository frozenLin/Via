"""Synthetic ZIPs, no external accounts, installs or network connections."""
import importlib.util
from pathlib import Path
import stat
import sys
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

for name in ("via-update", "via_auto_update"):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), Path(__file__).with_name(name+".py"))
    module = sys.modules[spec.name] = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)

import via_update as policy
import via_auto_update as auto


class Updates(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name).resolve()
        self.zip = self.root/"fixture.zip"

    def make(self, files):
        with zipfile.ZipFile(self.zip, "w") as f:
            for name, mode, data in files:
                i = zipfile.ZipInfo(name)
                i.external_attr = mode << 16
                f.writestr(i, data)

    def test_links_and_modes(self):
        base = "Via.app/Contents/Frameworks/F/"
        self.make([(base+"Current", stat.S_IFLNK | 0o777, "A"),
                   (base+"A/file", stat.S_IFREG | 0o755, "valid")])
        app = auto.unpack(self.zip)
        self.assertEqual((app/"Contents/Frameworks/F/Current/file").read_text(), "valid")
        self.assertEqual((app/"Contents/Frameworks/F/A/file").stat().st_mode & 0o777, 0o700)

    def test_ditto_metadata_is_not_an_executable_or_a_bundle_member(self):
        self.make([("Via.app/._Contents", stat.S_IFREG, bytes.fromhex("00051607")),
                   ("Via.app/Contents/file", stat.S_IFREG, "ok")])
        app = auto.unpack(self.zip)
        self.assertEqual(list(app.iterdir()), [app/"Contents"])

    def test_paths_and_special_files(self):
        for name, mode, data in [("Via.app/../out", stat.S_IFREG, "bad"), ("/tmp/out", stat.S_IFREG, "bad"),
                                 ("Via.app/Contents/a", stat.S_IFLNK, "x"),
                                 ("Via.app/Contents/Frameworks/f", stat.S_IFLNK, "../../out"),
                                 ("Via.app/Contents/f", stat.S_IFIFO, "")]:
            self.make([(name,mode,data)])
            with self.assertRaises(ValueError):
                auto.unpack(self.zip)

    def test_refuse_link_parent(self):
        path = "Via.app/Contents/Frameworks/F"
        self.make([(path, stat.S_IFLNK, "other"),(path+"/file",stat.S_IFREG,"bad")])
        with self.assertRaises((ValueError, OSError)):
            auto.unpack(self.zip)

    def test_no_download_on_development_or_while_active(self):
        with patch.object(auto, "download") as fetch, patch.object(policy, "inspect_app") as inspect:
            inspect.return_value = SimpleNamespace(distribution=False,version=(0,1,0))
            with self.assertRaises(ValueError):
                auto.apply((0,2,0),"v0.2.0","a"*64,500)
            inspect.return_value.distribution = True
            with patch.object(policy,"require_idle",side_effect=policy.Refusal("active")):
                self.assertEqual(auto.apply((0,2,0),"v0.2.0","a"*64,500),"busy")
            fetch.assert_not_called()

    def test_download_checks_length_and_digest(self):
        with patch.object(auto.subprocess, "run", side_effect=lambda *a, **kw:kw["stdout"].write(b"x")):
            with self.assertRaises(ValueError):
                auto.download(self.zip,"v0.8.1","f"*64,1)
            self.zip.unlink()
            with self.assertRaises(ValueError):
                auto.download(self.zip,"v0.8.1",auto.hashlib.sha256(b"x").hexdigest(),2)

    def test_release_tag_must_match_signed_app(self):
        old = SimpleNamespace(distribution=True, version=(0,1,0))
        with patch.object(policy, "require_idle"), patch.object(auto,"download"), patch.object(auto,"unpack"), \
                patch.object(policy,"inspect_app",return_value=old), patch.object(policy,"install") as install:
            for tag in ["v0.2.0","v0.2.1","../candidate"]:
                with self.assertRaises(ValueError):
                    auto.apply((0,2,0),tag,"a"*64,500)
            install.assert_not_called()


if __name__ == "__main__":
    unittest.main()
