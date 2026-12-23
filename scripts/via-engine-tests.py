#!/usr/bin/env python3
"""Check source-mode packaging with a tiny local Mach-O fixture. No downloads or real app bundles."""
from contextlib import redirect_stdout
import importlib
import io
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "engine/chromium"))
sys.path.insert(0, str(REPO / "scripts"))
import via_engine as via
import via_install
patcher = importlib.import_module("apply-patches")


class SourceBuild(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.engine = via.Engine(self.root, "local")
        self.work = self.engine.src
        self.key = self.work / via.KEYCHAIN
        self.key.parent.mkdir(parents=True)
        self.key.write_text("\n" * 28 + '''#if 0
const char kDefaultAccountName[] = "Chrome";
#else
const char kDefaultServiceName[] = "Chromium Safe Storage";
const char kDefaultAccountName[] = "Chromium";
#endif
extern "C" const char* CraEngineMain() { return kDefaultServiceName; }
__attribute__((objc_root_class)) @interface CraBrowser @end
@implementation CraBrowser @end
''')
        (self.work / "chrome").mkdir()
        (self.work / "chrome/VERSION").write_text("\n".join(
            k + "=" + v for k, v in zip(("MAJOR", "MINOR", "BUILD", "PATCH"), via.TAG.split("."))))
        self.patches = self.root / "patches"
        self.patches.mkdir()
        name = "keychain-service-name.patch"
        (self.patches / "series").write_text(name + "\n")
        shutil.copyfile(REPO / "engine/chromium/patches" / name, self.patches / name)
        env = patch.dict(os.environ, {"HOME": str(self.root), "PATH": str(self.root) + ":/usr/bin:/bin",
                                     "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}, clear=True)
        env.start()
        self.addCleanup(env.stop)
        self.git("init", "-q")
        self.git("remote", "add", "origin", "https://chromium.googlesource.com/chromium/src.git")
        self.git("add", ".")
        self.git("-c", "user.name=Via", "-c", "user.email=via@example.org", "commit", "-qm", "synthetic checkout")
        self.git("tag", via.TAG)
        revision = patch.object(via, "REVISION", self.git("rev-parse", "HEAD"))
        revision.start()
        self.addCleanup(revision.stop)

        # Stand in for GN's expensive chrome target. Compile only the tiny function above.
        self.ninja = self.root / "autoninja"
        self.ninja.write_text('''#!/bin/bash
set -eu
if [ "$5" = generate_bindings_all ]; then
    test "$3 $4" = "-j 1"
    touch "$2/blink-generated"
    exit 0
fi
test "$5" = chrome && test -f "$2/blink-generated" || exit 1
dir="$2/Cra.app/Contents/Frameworks/Cra Framework.framework"
version="$(git tag --points-at HEAD)"
base="$dir/Versions/$version"
mkdir -p "$base/Resources"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $version" \
    -c "Add :CFBundleExecutable string Cra Framework" "$base/Resources/Info.plist" >/dev/null
for helper in "Cra Helper" "Cra Helper (Renderer)" "Cra Helper (GPU)"; do
    exe="$base/Helpers/$helper.app/Contents/MacOS/$helper"
    mkdir -p "$(dirname "$exe")"
    touch "$exe" && chmod +x "$exe"
done
ln -sfn "Versions/$version/Cra Framework" "$dir/Cra Framework"
xcrun clang++ -std=c++20 -arch arm64 -O2 -flto=thin -Wl,-dead_strip -dynamiclib -framework Foundation \\
    components/os_crypt/common/keychain_password_mac.mm -o "$dir/Versions/$version/Cra Framework"
''')
        self.ninja.chmod(0o700)

    def git(self, *args):
        return subprocess.check_output(["git", "-C", self.work, *args], text=True).strip()

    def apply(self, mode=None):
        command = ["apply-patches.py", str(self.work), "--patches", str(self.patches), "--no-hooks"]
        if mode:
            command += ["--via-build", mode]
        with patch.object(sys, "argv", command), redirect_stdout(io.StringIO()):
            self.assertEqual(patcher.main(), 0)

    def prepare(self, mode="local"):
        self.apply(mode)
        engine = via.Engine(self.root, mode)
        engine.applied(save=True)
        engine.out.mkdir(parents=True, exist_ok=True)
        (engine.out / "args.gn").write_text('target_cpu = "arm64"\n')
        via.write(engine.out / ".via-gn.json", engine.build_state())
        return engine

    def test_source_variants_and_reapply(self):
        for mode in ("local", "test"):
            self.apply(mode)
            before = self.key.stat().st_mtime_ns
            self.apply(mode)
            self.assertEqual(self.key.stat().st_mtime_ns, before)
            self.assertIn(via.PRODUCTS[mode][1], self.key.read_text())
        self.apply()
        self.assertIn("Cra Safe Storage", self.key.read_text())
        self.assertNotIn("via-source:", self.key.read_text())

    def test_both_outputs_share_checkout_without_crossing_products(self):
        local = self.prepare()
        local.compile()
        test = self.prepare("test")
        test.compile()
        local.verify()
        test.verify()
        with self.assertRaisesRegex(ValueError, "service"):
            local.verify(test.out / via.FRAMEWORK)
        with self.assertRaisesRegex(ValueError, "apply"):
            local.compile()

    def test_receipt_required_and_modified_copy_rejected(self):
        engine = self.prepare()
        with self.assertRaisesRegex(ValueError, "no local receipt"):
            engine.verify()
        engine.compile()
        fw = shutil.copytree(engine.out / via.FRAMEWORK, self.root / "package", symlinks=True)
        engine.verify(fw)
        (fw / "resource").write_text("changed")
        with self.assertRaisesRegex(ValueError, "changed"):
            engine.verify(fw)
        (fw / "escape").symlink_to(self.key)
        with self.assertRaisesRegex(ValueError, "symlink"):
            engine.verify(fw)

    def test_modified_source_version_or_configuration_rejected(self):
        engine = self.prepare()
        (engine.out / "args.gn").write_text("changed")
        with self.assertRaisesRegex(ValueError, "run gen"):
            engine.compile()
        (self.work / "chrome/VERSION").write_text("MAJOR=0\nMINOR=0\nBUILD=0\nPATCH=0\n")
        with self.assertRaisesRegex(ValueError, "version"):
            engine.checkout()

    def test_failed_build_drops_prior_receipt(self):
        engine = self.prepare()
        engine.compile()
        self.ninja.write_text("#!/bin/bash\nexit 1\n")
        with self.assertRaises(subprocess.CalledProcessError):
            engine.compile()
        self.assertFalse(engine.record.exists())

    def test_missing_renderer_and_modified_overlay(self):
        engine = self.prepare()
        engine.compile()
        helper = next((engine.out / via.FRAMEWORK).rglob("Cra Helper (Renderer)"))
        helper.unlink()
        with self.assertRaisesRegex(ValueError, "helper"):
            engine.verify()
        self.key.write_text(self.key.read_text() + "// modified\n")
        with self.assertRaisesRegex(ValueError, "engine inputs changed"):
            engine.compile()

    def test_worker_limit(self):
        engine = self.prepare()
        for jobs in (0, (os.cpu_count() or 1) + 1):
            with patch.dict(os.environ, VIA_JOBS=str(jobs)), self.assertRaisesRegex(ValueError, "VIA_JOBS"):
                engine.compile()

    def test_reject_unpinned_checkout_and_linked_output(self):
        with patch.object(via, "REVISION", "0" * 40), self.assertRaisesRegex(ValueError, "revision"):
            self.engine.checkout()
        self.git("remote", "set-url", "origin", "https://example.org/src.git")
        with self.assertRaisesRegex(ValueError, "repository"):
            self.engine.checkout()
        (self.work / "out").symlink_to(self.root)
        with self.assertRaisesRegex(ValueError, "linked"):
            via.Engine(self.root, "test")

    def test_prebuilt_service_alone_is_insufficient(self):
        engine = self.prepare()
        source = self.key.read_text().replace(via.marker(engine.product), "missing")
        self.key.write_text(source)
        for target in ("generate_bindings_all", "chrome"):
            subprocess.run([self.ninja, "-C", engine.out, "-j", "1", target], cwd=self.work, check=True)
        with self.assertRaisesRegex(ValueError, "source marker"):
            engine.receipt(engine.out / via.FRAMEWORK)


class InstallTests(unittest.TestCase):
    def test_atomic_replace_and_failed_final_verification(self):
        with tempfile.TemporaryDirectory() as folder:
            build = Path(folder).resolve()
            app = build / ".via-stage.fixture/ViaTest.app"
            dest = build / app.name
            (app / "Contents").mkdir(parents=True)
            (app / "Contents/current").touch()
            with patch.object(via_install, "BUILD", build), patch.object(subprocess, "run") as verify:
                via_install.install(app)
                verify.assert_called_once_with(["/usr/bin/codesign", "--verify", "--deep", "--strict", dest], check=True)
                previous = dest.stat().st_ino
                (app / "Contents").mkdir(parents=True)
                (app / "Contents/replacement").touch()
                verify.side_effect = subprocess.CalledProcessError(1, "codesign")
                with self.assertRaises(subprocess.CalledProcessError):
                    via_install.install(app)
                self.assertTrue((dest / "Contents/current").is_file())
                verify.side_effect = None
                via_install.install(app)
                self.assertTrue((dest / "Contents/replacement").is_file())
                self.assertEqual(dest.stat().st_ino, previous)
                with self.assertRaisesRegex(ValueError, "staging"):
                    via_install.install(dest)

    def test_source_never_runs_compat_or_engine_download(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            for name in ("scripts/dev.sh", "scripts/via-framework.py", "scripts/via_install.py",
                         "engine/chromium/via_engine.py"):
                (root / name).parent.mkdir(exist_ok=True, parents=True)
                shutil.copyfile(REPO / name, root / name)
            env = {"PATH": os.environ["PATH"], "VIA_BUILD": "test", "VIA_SIGN_IDENTITY": "fixture",
                   "CHROMIUM_ROOT": str(root / "no-checkout")}
            command = ["/bin/bash", root / "scripts/dev.sh", "--bundle"]
            result = subprocess.run(command, env=env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"VIA_ENGINE=source", result.stderr)
            env["VIA_ENGINE"] = "source"
            result = subprocess.run(command, env=env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"Via source engine", result.stderr)
            self.assertFalse((root / "build").exists())
            result = subprocess.run([sys.executable, "-BI", root / "scripts/via-framework.py", "ViaTest.app"],
                                    env=env, capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b"explicit compatibility", result.stderr)


if __name__ == "__main__":
    unittest.main()
