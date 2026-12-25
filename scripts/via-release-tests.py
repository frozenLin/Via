#!/usr/bin/env python3
"""Isolated release policy tests. No signing, authorization or network access."""
import datetime
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("via_release", Path(__file__).with_name("via-release.py"))
release = importlib.util.module_from_spec(spec)
spec.loader.exec_module(release)
TEAM = "X" * 10
SIGNER = release.fingerprint(b"test input")
SELECTOR = "A" * 40


def grants():
    now = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None)
    return {
        "CreationDate": now - datetime.timedelta(days=2),
        "ExpirationDate": now + datetime.timedelta(days=5),
        "ProvisionsAllDevices": True, "Platform": ["OSX"],
        "DeveloperCertificates": [b"test input"], "TeamIdentifier": [TEAM],
        "Entitlements": {release.TEAM: TEAM, release.APP_ID: TEAM + "." + release.BUNDLE,
                         "keychain-access-groups": [TEAM + ".*"], release.BROWSER: True, "unrelated": True},
    }


class ProfileTests(unittest.TestCase):
    def test_grant_allowlist_and_exact_groups(self):
        data = grants()
        ent = release.claims(data, TEAM, SIGNER)
        self.assertNotIn("unrelated", ent)
        self.assertEqual(len(ent["keychain-access-groups"]), 4)
        self.assertIn(ent[release.APP_ID] + ".webauthn", ent["keychain-access-groups"])
        data["Entitlements"]["keychain-access-groups"] = ent["keychain-access-groups"]
        self.assertEqual(ent, release.claims(data, TEAM, SIGNER))

    def test_reject_unusable_profile(self):
        for field, value in [
                ("ExpirationDate", datetime.datetime(2000, 1, 1)), ("CreationDate", datetime.datetime(2100, 1, 1)),
                ("Platform", ["iOS"]), ("ProvisionsAllDevices", False), ("ProvisionedDevices", ["device"]),
                ("DeveloperCertificates", [b"other"]), ("TeamIdentifier", ["other"]),
                (release.TEAM, "other"), (release.APP_ID, TEAM + ".*"), (release.BROWSER, False),
                ("keychain-access-groups", ["*"]), ("get-task-allow", True), ("com.apple.security.get-task-allow", True)]:
            with self.subTest(field=field), self.assertRaises(release.Refusal):
                data = grants()
                target = data["Entitlements"] if "." in field or "-" in field else data
                target[field] = value
                release.claims(data, TEAM, SIGNER)

    def test_specific_developer_id_required(self):
        def identity(name):
            return ('  1) ' + SELECTOR + ' "' + name + ': Fixture (' + TEAM + ')"\n').encode()
        with patch.dict(os.environ, VIA_SIGN_IDENTITY=SELECTOR):
            with patch.object(release, "tool", return_value=identity("Apple Development")), self.assertRaises(release.Refusal):
                release.identity()
            valid = identity("Developer ID Application")
            entry = f"SHA-256 hash: {SIGNER}\nSHA-1 hash: {SELECTOR}\n".encode()
            self.assertEqual(len(SIGNER), 64)
            with patch.object(release, "tool", side_effect=[valid, entry + entry]):
                self.assertEqual(release.identity(), (SIGNER, TEAM))
            other = entry.replace(SIGNER.encode(), b"B" * 64)
            for records in (b"", entry + other, entry.replace(SELECTOR.encode(), b"C" * 40)):
                with patch.object(release, "tool", side_effect=[valid, records]), self.assertRaises(release.Refusal):
                    release.identity()
            os.environ["VIA_SIGN_IDENTITY"] = ""
            with patch.object(release, "tool", return_value=valid), self.assertRaises(release.Refusal):
                release.identity()


class DistributionTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.app = Path(tmp.name).resolve() / ".via-stage.test" / "Via.app"
        self.contents = self.app / "Contents"
        self.contents.mkdir(parents=True)
        self.info = self.contents / "Info.plist"
        self.info.write_bytes(plistlib.dumps({"CFBundleIdentifier": release.BUNDLE, "ViaEngineMode": "source",
                                               "CFBundleShortVersionString": "0.11.0", "CFBundleVersion": "14",
                                               "CFBundleExecutable": "Via", "NSAppleScriptEnabled": False}))
        stage = patch.dict(release.check_stage.__globals__, BUILD=self.app.parent.parent)
        stage.start()
        self.addCleanup(stage.stop)

    def prepare(self):
        with patch.object(release, "preflight", return_value=(None, release.entitlements(None, TEAM, SIGNER))):
            release.prepare(self.app)

    def test_only_web_schemes_and_no_automatic_grants(self):
        self.prepare()
        info = plistlib.loads(self.info.read_bytes())
        self.assertIs(info["ViaDistribution"], True)
        self.assertEqual(info["CFBundleURLTypes"][0]["CFBundleURLSchemes"], ["http", "https"])
        self.assertFalse((self.contents / "embedded.provisionprofile").exists())
        self.assertNotIn(release.BROWSER, plistlib.loads((self.app.parent / "Via.entitlements").read_bytes()))

    def test_only_explicit_preview_formats(self):
        self.prepare()
        info = plistlib.loads(self.info.read_bytes())
        types = info["CFBundleDocumentTypes"]
        self.assertEqual([row["CFBundleTypeName"] for row in types],
                         ["HTML", "PDF", "Markdown", "CSV", "Office", "Images", "Videos"])
        for row in types:
            self.assertEqual(row["CFBundleTypeRole"], "Viewer")
            self.assertEqual(row["LSHandlerRank"], "Alternate")
        extensions = [ext for row in types for ext in row["CFBundleTypeExtensions"]]
        self.assertCountEqual(extensions, ("html htm shtml shtm pdf md markdown csv doc docx xls xlsx ppt pptx "
                                           "png jpg jpeg jpe gif bmp dib tiff tif webp heic heif hif avif mov qt mp4 mpg4 m4v webm avi vfw mpg mpeg mpe m75 m15").split())
        identifiers = [uti for row in types for uti in row["LSItemContentTypes"]]
        self.assertEqual(len(identifiers), len(set(identifiers)))
        self.assertFalse(set(identifiers) & {"public.data", "public.content", "public.item", "public.text",
                                             "public.source-code", "public.plain-text", "public.image", "public.movie"})
        self.assertEqual(types[2]["LSItemContentTypes"], ["net.daringfireball.markdown"])
        self.assertEqual(types[3]["LSItemContentTypes"], ["public.comma-separated-values-text"])

    def test_document_policy_across_upgrade(self):
        self.prepare()
        info = plistlib.loads(self.info.read_bytes())
        release.verify_metadata(info)
        previous = dict(info, CFBundleShortVersionString="0.10.1", CFBundleVersion="13")
        with self.assertRaises(release.Refusal):
            release.verify_metadata(previous)
        del previous["CFBundleDocumentTypes"]
        release.verify_metadata(previous)
        for change in [dict(CFBundleVersion="14"), dict(CFBundleVersion="invalid"),
                       dict(CFBundleURLTypes=[]), dict(NSAppleScriptEnabled=True)]:
            with self.subTest(change=change), self.assertRaises(release.Refusal):
                release.verify_metadata(dict(previous, **change))
        info["CFBundleDocumentTypes"][0]["LSItemContentTypes"].append("public.data")
        with self.assertRaises(release.Refusal):
            release.verify_metadata(info)

    def test_distribution_only_in_dedicated_source_stage(self):
        for mode, engine, flag in [("local", "source", "--bundle"), ("test", "source", "--stage"),
                                   ("local", "compat", "--stage")]:
            env = {"PATH": os.environ["PATH"], "VIA_BUILD": mode, "VIA_ENGINE": engine, "VIA_DISTRIBUTION": "1"}
            result = subprocess.run(["/bin/bash", release.ROOT / "scripts/dev.sh", flag], capture_output=True, env=env)
            self.assertEqual(result.returncode, 2)
            self.assertIn(b"Distribution requires", result.stderr)

    def test_notary_opt_in(self):
        with patch.object(sys, "argv", ["release", "notarize", str(self.app)]), \
                patch.object(release, "notarize") as submit, self.assertRaises(release.Refusal):
            release.main()
        submit.assert_not_called()

    def test_dry_run_cannot_upload_or_write(self):
        with patch.dict(os.environ, VIA_NOTARY_PROFILE="fixture"), patch.object(release, "tool") as tool, \
                patch.object(release, "verify") as verify:
            release.notarize(self.app, submit=False)
            verify.assert_called_once_with(self.app, ticket=False)
            tool.assert_not_called()
            self.assertEqual(list(self.app.parent.iterdir()), [self.app])

    def test_ticket_required_and_zip_rebuilt(self):
        for status in ("Invalid", "In Progress", "Accepted"):
            checks = []

            def process(*args, **kwargs):
                if args[0] == "/usr/bin/ditto":
                    self.assertTrue({"--norsrc", "--noextattr", "--noacl", "--keepParent"} <= set(args))
                    args[-1].write_bytes(b"stapled" if "staple" in checks else b"first")
                elif "submit" in args:
                    self.assertIn("--wait", args)
                    self.assertIn("--keychain-profile", args)
                    return json.dumps({"status": status}).encode()
                elif "staple" in args:
                    checks.append("staple")
                else:
                    self.fail("Unexpected command")

            with self.subTest(status=status), patch.dict(os.environ, VIA_NOTARY_PROFILE="fixture"), \
                    patch.object(release, "tool", side_effect=process), \
                    patch.object(release, "verify", side_effect=lambda app, ticket: checks.append(ticket)):
                final = self.app.parent / "Via-notarized.zip"
                if status == "Accepted":
                    release.notarize(self.app, submit=True)
                    self.assertEqual(final.read_bytes(), b"stapled")
                    self.assertEqual(checks, [False, "staple", True])
                else:
                    with self.assertRaises(release.Refusal):
                        release.notarize(self.app, submit=True)
                    self.assertFalse(final.exists())
                    self.assertEqual(checks, [False])

    def test_unsigned_or_unstapled_never_approved(self):
        self.prepare()
        (self.contents / "Resources").mkdir()
        (self.contents / "Resources/engine-source").write_text(json.dumps(
            {"mode": "source", "product": "Via", "arch": "arm64"}))
        calls = []

        def process(*args, **kwargs):
            calls.append(args)
            if args[0] == "scripts/macho-files.sh":
                return (str(self.contents / "MacOS/Via") + "\0").encode()
            if "--entitlements" in args:
                return (self.app.parent / "Via.entitlements").read_bytes()
            if len(args) > 2 and args[1] == "-d" and args[2].startswith("--extract-certificates="):
                Path(args[2].split("=", 1)[1] + "0").write_bytes(b"test input")
            if "stapler" in args:
                raise release.Refusal("no ticket")
            return b""

        description = "TeamIdentifier=" + TEAM + "\nflags=0x10000(runtime)\n"
        with patch.object(release, "tool", side_effect=process):
            with patch.object(release, "signature", return_value=description):
                with self.assertRaisesRegex(release.Refusal, "timestamp"):
                    release.verify(self.app, ticket=True)
            with patch.object(release, "signature", return_value=description + "Timestamp=present"):
                with self.assertRaisesRegex(release.Refusal, "no ticket"):
                    release.verify(self.app, ticket=True)
                self.assertTrue(any(arg.startswith("-R=anchor apple generic") for cmd in calls
                                    for arg in cmd if isinstance(arg, str)))


if __name__ == "__main__":
    unittest.main()
