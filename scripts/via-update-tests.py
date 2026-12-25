"""Exercise the update policy and APFS swap in disposable folders only."""
import importlib.util
import json
import os
import subprocess
import sys
from dataclasses import replace
from pathlib import Path
import plistlib
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("via_update", Path(__file__).with_name("via-update.py"))
update = importlib.util.module_from_spec(spec)
spec.loader.exec_module(update)


def record(build):
    return update.Build((0, build, 0), build, (159, 0, 8154, 113), "a" * 40,
                        False, b"certificate", b"requirement", b"team", {"Via": b"camera"}, {"Via": str(build)})


class PolicyTests(unittest.TestCase):
    def test_forward_only(self):
        old, new = record(3), record(4)
        update.compare(old, new)
        update.compare(old, replace(new, version=old.version))
        for change in [dict(version=(0, 2, 3)), dict(number=2), dict(number=3),
                       dict(engine=(159, 0, 8154, 112)), dict(revision="b" * 40), dict(distribution=True),
                       dict(certificate=b"rotated"), dict(requirement=b"replacement"), dict(team=b"other"),
                       dict(permissions={"Via": b"camera", "helper": b"location"})]:
            with self.subTest(keys=list(change)), self.assertRaises(update.Refusal):
                update.compare(old, replace(new, **change))

    def test_developer_id_adoption_is_one_way_and_explicit(self):
        old = record(7)
        new = replace(record(8), distribution=True, certificate=b"id", requirement=b"release")
        update.compare(old, new, adopt=True)
        for a, b in [(old, record(8)), (new, old), (new, new), (old, replace(new, team=b"other")),
                     (old, replace(new, number=7)), (old, replace(new, permissions={})),
                     (old, replace(new, engine=(158, 1, 2, 3)))]:
            with self.assertRaises(update.Refusal):
                update.compare(a, b, adopt=True)
        with self.assertRaises(update.Refusal):
            update.compare(old, new)

    def test_reject_truncated_or_non_numeric_version(self):
        for raw in ["1.2", "1.2.3.4", "0.0.x", "1.2.3 beta", "01.2.3", 123, True, "１.2.3"]:
            with self.assertRaises(update.Refusal):
                update.version(raw, 3)

    def test_wrong_mode_and_product(self):
        good = dict(CFBundleIdentifier="com.leyontech.via", CFBundleExecutable="Via",
                    CFBundleShortVersionString="0.4.0", CFBundleVersion="4", ViaEngineMode="source")
        self.assertEqual(update.manifest(good), ((0, 4, 0), 4, False))
        for change in [dict(CFBundleIdentifier="com.leyontech.via.test"), dict(CFBundleExecutable="ViaTest"),
                       dict(ViaEngineMode="compat"), dict(ViaDistribution="yes"),
                       dict(CFBundleURLTypes=[{}]), dict(CFBundleDocumentTypes=[{}]),
                       dict(NSAppleScriptEnabled=True), dict(SUFeedURL="x")]:
            with self.assertRaises(update.Refusal):
                update.manifest(dict(good, **change))

    def test_serving_version_excludes_ended_and_zero_percent(self):
        def row(tag, fraction, ended=False):
            serving = dict(startTime="2026-01-01T00:00:00Z")
            if ended:
                serving["endTime"] = "2026-01-02T00:00:00Z"
            return dict(name=update.PREFIX + tag + "/releases/1", version=tag,
                        serving=serving, fraction=fraction)
        rows = [row("159.0.123.10", 1), row("159.0.123.9", 0.99), row("160.0.2.3", 0.005),
                row("161.0.2.3", 1, True), row("160.0.2.4", 0)]
        self.assertEqual(update.serving(rows), ((159, 0, 123, 10), (160, 0, 2, 3)))
        for bad in [[], [rows[2]], [dict(rows[0], name="wrong")], [row("159.0.123.9", -1)]]:
            with self.assertRaises(update.Refusal):
                update.serving(bad)

    def test_quarantined_root_cannot_lose_its_label(self):
        with patch.object(update, "run") as run:
            run.return_value.stdout = b"com.apple.quarantine\n"
            with self.assertRaises(update.Refusal):
                update.check_origin(Path("Via.app"))

    def test_unexpected_privileges(self):
        for executable, rights in [("MacOS/Via", {"com.apple.security.get-task-allow": True}),
                                   ("MacOS/CraPluginHost", {"com.apple.security.cs.allow-jit": True})]:
            with self.assertRaises(update.Refusal):
                update.entitlements(Path(executable), rights, False)

    def test_running_app_detection(self):
        with patch.object(update, "run") as run:
            for name in ("Via", "/Applications/Via.app/Contents/MacOS/Via",
                         str(update.via_install.BUILD / "Via.app/Contents/Helpers/Cra Helper")):
                run.return_value.stdout = name.encode() + b"\n"
                with self.assertRaises(update.Refusal):
                    update.require_idle()
            run.return_value.stdout = b"ViaTest\n"
            update.require_idle()

    def test_receipt_bound_to_product_and_framework(self):
        with TemporaryDirectory() as tmp:
            contents = Path(tmp).resolve()
            folder = contents / "Resources"
            folder.mkdir()
            receipt = dict(mode="source", arch="arm64", product="Via", keychain="Via Safe Storage",
                           tag="159.0.123.1", revision="a"*40, inputs="b"*64, gn="c"*64, framework="d"*64)
            framework = contents / "Frameworks/Cra Framework.framework/Versions" / receipt["tag"]
            (framework / "Resources").mkdir(parents=True)
            (framework.parent / "Current").symlink_to(receipt["tag"])
            (framework.parents[1] / "Cra Framework").symlink_to("Versions/Current/Cra Framework")
            (framework / "Resources/Info.plist").write_bytes(update.plistlib.dumps(
                dict(CFBundleShortVersionString=receipt["tag"], CFBundleExecutable="Cra Framework")))
            binary = framework / "Cra Framework"
            binary.write_bytes(b"Via Safe Storage\0via-source:Via:" + b"a"*40 + b"\0")
            path = folder / "engine-source"
            path.write_text(json.dumps(receipt))
            self.assertEqual(update.engine(contents), ((159, 0, 123, 1), receipt["revision"]))
            for change in [dict(mode="compat"), dict(product="ViaTest"), dict(arch="x86_64"),
                           dict(gn=""), dict(revision="e"*40), dict(keychain="VQA Safe Storage")]:
                path.write_text(json.dumps(dict(receipt, **change)))
                with self.assertRaises(update.Refusal):
                    update.engine(contents)
            path.write_text(json.dumps(receipt))
            current = framework.parent / "Current"
            current.unlink()
            current.symlink_to("other")
            with self.assertRaises(update.Refusal):
                update.engine(contents)
            current.unlink()
            current.symlink_to(receipt["tag"])
            binary.write_bytes(b"Via Safe Storage\0")
            with self.assertRaises(update.Refusal):
                update.engine(contents)


class StagingTests(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name).resolve()
        self.build = root / "build"
        self.live = self.build / "Via.app"
        self.incoming = root / "incoming/Via.app"
        for app, build in ((self.live, 3), (self.incoming, 4)):
            (app / "Contents").mkdir(mode=0o700, parents=True)
            (app / "Contents/version").write_text(str(build))
        self.patch(update.via_install, "BUILD", self.build)
        self.idle = self.patch(update, "require_idle")
        self.verify = self.patch(update, "inspect_app", side_effect=self.read)
        # Replace just the final signature check: via_install still exchanges real directory inodes.
        system = subprocess.run
        self.sign = self.patch(subprocess, "run", side_effect=lambda args, **kw:
                               None if args[0] == "/usr/bin/codesign" else system(args, **kw))

    def patch(self, *args, **kwargs):
        p = patch.object(*args, **kwargs)
        self.addCleanup(p.stop)
        return p.start()

    def read(self, app):
        return record(int((app / "Contents/version").read_text()))

    def test_development_packaging_cannot_cross_release_channel(self):
        staged = self.build / ".via-stage.test/Via.app"
        staged.parent.mkdir()
        self.incoming.rename(staged)
        def channel(app, release):
            path = app / "Contents/Info.plist"
            path.write_bytes(plistlib.dumps({"ViaDistribution": True} if release else {}))
        for existing, incoming in [(True, False), (False, True)]:
            channel(self.live, existing)
            channel(staged, incoming)
            with self.assertRaises(ValueError):
                update.via_install.install_development(staged)
            self.assertEqual(self.read(self.live), record(3))
        channel(staged, False)
        with update.via_install.installation_lock(), self.assertRaises(BlockingIOError):
            update.via_install.install_development(staged)
        update.via_install.install_development(staged)
        self.assertEqual(self.read(self.live), record(4))

    def test_install_keeps_parent_and_does_not_consume_input(self):
        inode = self.live.stat().st_ino
        update.install(self.incoming)
        self.assertEqual(self.live.stat().st_ino, inode)
        self.assertEqual(self.read(self.live), record(4))
        self.assertEqual(self.read(self.incoming), record(4))
        self.assertFalse(list(self.build.glob(".via-stage.*")))

    def test_running_or_relaunched_browser_stops_swap(self):
        for checks in ([update.Refusal("active")], [None, update.Refusal("active")]):
            self.idle.side_effect = checks
            with self.assertRaises(update.Refusal):
                update.install(self.incoming)
            self.assertEqual(self.read(self.live), record(3))

    def test_denied_keychain_check_never_swaps_or_consumes_a_candidate(self):
        def signed(app):
            result = self.read(app)
            return replace(result, distribution=result.number == 4)
        self.verify.side_effect = signed
        with patch.object(update, "verify_transition", side_effect=update.Refusal("not authorized")) as probe:
            with self.assertRaises(update.Refusal):
                update.install(self.incoming, adopt=True)
            probe.assert_called_once()
        self.assertEqual(self.read(self.live), record(3))
        self.assertEqual(self.read(self.incoming), record(4))
        self.assertFalse(list(self.build.glob(".via-stage.*")))

    def test_automatic_install_cannot_substitute_another_candidate(self):
        with self.assertRaises(update.Refusal):
            update.install(self.incoming, expected=record(5))
        self.assertEqual(self.read(self.live), record(3))

    def test_bad_copy_is_never_installed(self):
        def reject_stage(app):
            if app.parent.name.startswith(".via-stage."):
                return replace(self.read(app), hashes={"Via": "changed"})
            return self.read(app)
        self.verify.side_effect = reject_stage
        with self.assertRaises(update.Refusal):
            update.install(self.incoming)
        self.assertEqual(self.read(self.live), record(3))

    def test_failed_postflight_restores_original(self):
        def reject_new(app):
            build = self.read(app)
            if app == self.live and build.number == 4:
                raise update.Refusal("invalid")
            return build
        self.verify.side_effect = reject_new
        with self.assertRaises(update.Refusal):
            update.install(self.incoming)
        self.assertEqual(self.read(self.live), record(3))

    def test_rejected_final_signature_rolls_back(self):
        system = self.sign.side_effect
        def invalid(args, **kwargs):
            if args[0] == "/usr/bin/codesign":
                raise subprocess.CalledProcessError(1, "codesign")
            return system(args, **kwargs)
        self.sign.side_effect = invalid
        with self.assertRaises(subprocess.CalledProcessError):
            update.install(self.incoming)
        self.assertEqual(self.read(self.live), record(3))
        self.assertFalse(list(self.build.glob(".via-stage.*")))

    def test_layout_rejects_links_shared_files_and_special_files(self):
        link = self.incoming / "Contents/other"
        for create in (lambda: link.symlink_to(self.live), lambda: os.link(self.live/"Contents/version", link),
                       lambda: os.mkfifo(link)):
            create()
            with self.assertRaises(update.Refusal):
                update.layout(self.incoming)
            link.unlink()


if __name__ == "__main__":
    unittest.main()
