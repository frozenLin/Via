"""Distribution gates with temporary fixtures. No real signing, mount or submission."""
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location("distribution", Path(__file__).with_name("via-dmg.py"))
dmg = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dmg)


class Distribution(unittest.TestCase):
    def setUp(self):
        stage = tempfile.TemporaryDirectory()
        self.addCleanup(stage.cleanup)
        self.app = Path(stage.name) / "Via.app"
        self.app.mkdir()
        self.file = self.app / "Via"
        self.file.write_bytes(b"demo")
        self.image = self.app.parent / dmg.IMAGE

    def test_content_includes_permissions_and_links(self):
        before = dmg.contents(self.app)
        self.file.write_bytes(b"Demo")
        self.assertNotEqual(before, dmg.contents(self.app))
        self.file.write_bytes(b"demo")
        self.file.chmod(0o700)
        self.assertNotEqual(before, dmg.contents(self.app))
        (self.app / "alias").symlink_to("Via")
        self.assertEqual(dmg.contents(self.app)[Path("alias")], ("link", "Via"))

    def test_rejects_external_link(self):
        (self.app / "link").symlink_to("..")
        with self.assertRaises(dmg.release.Refusal):
            dmg.contents(self.app)

    def test_rejects_private_files(self):
        for name in ("Cookies", "Login Data", ".DS_Store", "snapshot.aea", "identity.p12", "debug.log"):
            self.file.rename(self.app / name)
            with self.assertRaises(dmg.release.Refusal):
                dmg.contents(self.app)
            (self.app / name).rename(self.file)

    def test_submission_requires_both_action_and_opt_in(self):
        for args in (["submit"], ["verify", "--submit-to-apple"]):
            with patch.object(sys, "argv", ["via-dmg", *args, str(self.app)]), patch.object(dmg, "run") as tool:
                with self.assertRaises(dmg.release.Refusal):
                    dmg.main()
                tool.assert_not_called()

    def test_codesign_uses_the_verified_system_selector(self):
        selector = "ab" * 20
        with patch.dict(dmg.os.environ, VIA_SIGN_IDENTITY=selector), \
                patch.object(dmg.release, "identity", return_value=("cd" * 32, "team")) as validate, \
                patch.object(dmg, "run") as tool, patch.object(dmg.os, "link"):
            dmg.create(self.app, self.image)
            validate.assert_called_once_with()
            self.assertEqual(tool.call_args.args[:3], ("/usr/bin/codesign", "--sign", selector.upper()))

    def test_no_replace_image(self):
        self.image.write_bytes(b"previous")
        with patch.object(dmg.release, "identity", return_value=("fake", "team")), patch.object(dmg, "run") as tool:
            with self.assertRaises(dmg.release.Refusal):
                dmg.create(self.app, self.image)
            tool.assert_not_called()
        self.assertEqual(self.image.read_bytes(), b"previous")

    def test_modified_payload_detaches_and_fails(self):
        self.image.touch()
        with patch.object(dmg.release, "signature", return_value="fixture"), \
                patch.object(dmg.release, "team_id", return_value="synthetic-team"), \
                patch.object(dmg, "run") as tool:
            with self.assertRaises(dmg.release.Refusal):
                dmg.verify_image(self.app, self.image, dmg.contents(self.app), ticket=True)
            self.assertEqual(tool.call_args.args[1], "detach")


if __name__ == "__main__":
    unittest.main()
