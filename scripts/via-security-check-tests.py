#!/usr/bin/env python3
"""Synthetic feeds and a fake launchd. Never register, authenticate or install."""
import importlib.util
import json
import os
from pathlib import Path
import tempfile
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import patch, Mock

spec = importlib.util.spec_from_file_location("checks", Path(__file__).with_name("via-security-check.py"))
checks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checks)


def release(version="0.8.1", **attrs):
    asset = dict(name="Via-notarized.zip", state="uploaded", size=200, digest="sha256:" + "a"*64)
    return dict(tag_name="v" + version, draft=False, prerelease=False, assets=[dict(asset, **attrs)])


class FeedTests(unittest.TestCase):
    def setUp(self):
        self.current = SimpleNamespace(version=(0, 8, 0), engine=(159, 0, 8000, 1), distribution=True)
        self.api = Mock()
        self.api.via_install.BUILD = Path("/fixture")
        self.api.show.side_effect = lambda v: ".".join(map(str, v))
        self.api.stable.return_value = ((159, 0, 8000, 2), (160, 0, 8300, 1))
        self.api.inspect_app.return_value = self.current
        self._github = checks.github
        self.gh = patch.object(checks, "github").start()
        self.addCleanup(patch.stopall)
        self.repo = dict(id=1508327917, full_name="frozenLin/Via", private=True, visibility="private")
        self.feed = [release()]
        self.gh.side_effect = lambda endpoint, fields: self.feed if "releases" in endpoint else self.repo
        self.apply = patch.object(checks, "apply", return_value="installed").start()

    def test_empty_feed_draft_and_prerelease(self):
        self.feed = [dict(release(), draft=True), dict(release(), prerelease=True)]
        self.assertIsNone(checks.candidate())
        self.feed = []
        self.assertIsNone(checks.candidate())

    def test_cli_does_not_forward_user_environment(self):
        source = self._github
        with patch.dict(os.environ, {"GH_TOKEN":"sample","GH_DEBUG":"api","GH_HOST":"example.invalid"}), \
             patch.object(checks.shutil, "which", return_value="/fixture/gh"), \
             patch.object(checks.subprocess, "run", return_value=SimpleNamespace(stdout=b"[]")) as run:
            source("/releases", "[]")
            args, options = run.call_args
            self.assertNotIn("sample", args[0])
            self.assertFalse(set(("GH_TOKEN","GH_DEBUG","GH_HOST")) & options["env"].keys())
            self.assertEqual(options["env"]["GH_PROMPT_DISABLED"], "1")
            self.assertIn("github.com", args[0])

    def test_pinned_repo_accepts_private_and_public_releases(self):
        for visibility in ("private", "public"):
            with self.subTest(visibility=visibility):
                self.repo.update(private=visibility == "private", visibility=visibility)
                self.assertEqual(checks.candidate(), ((0, 8, 1), "v0.8.1", "a"*64, 200))

    def test_rejects_unverified_identity_before_reading_releases(self):
        trusted = self.repo
        for private in (True, False):
            repo = dict(trusted, private=private, visibility="private" if private else "public")
            for field, value in [("id", checks.REPO_ID + 1), ("id", str(checks.REPO_ID)),
                                 ("id", float(checks.REPO_ID)), ("id", True), ("id", None),
                                 ("full_name", "example/Via"), ("full_name", 1),
                                 ("private", not private), ("private", int(private)), ("private", "true"),
                                 ("visibility", "internal"), ("visibility", None)]:
                self.repo = {**repo, field: value}
                with self.subTest(private=private, field=field, value=value), self.assertRaises(ValueError):
                    checks.candidate()
        self.assertTrue(all(call.args[0] == "" for call in self.gh.call_args_list))

    def test_asset_validation(self):
        row = release()
        for bad in [release("1.2"), release("1.2.3-rc"), release("1.2.3\n"), release("01.2.3"),
                    release(state="new"), release(size=True), release(size=0), release(size=2**30+1),
                    release(name="Via.app"), release(digest=None), release(digest="a"*64),
                    dict(row, assets=row["assets"]*2), dict(row, draft=None)]:
            self.feed = [bad]
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                checks.candidate()

    def test_highest_version_selected(self):
        self.feed = [release("0.8.8"), release("0.8.11"), release("0.8.9")]
        self.assertEqual(checks.candidate(), ((0,8,11), "v0.8.11", "a"*64, 200))

    def test_check_only_and_engine_lag(self):
        state = checks.evaluate(self.api, False)
        self.assertEqual((state["release"],state["chrome"]), ("available","behind"))
        self.apply.assert_not_called()

    def test_distribution_only_and_no_downgrade(self):
        self.current.distribution = False
        self.assertEqual(checks.evaluate(self.api, True)["release"],"blocked")
        self.current.distribution = True
        for old in ["0.7.1","0.8.0"]:
            self.feed = [release(old)]
            self.assertEqual(checks.evaluate(self.api, True)["release"],"no_newer")
        self.apply.assert_not_called()

    def test_update_contract_and_rejections(self):
        for action in ["installed","busy","deferred","unchanged"]:
            self.apply.return_value = action
            self.assertEqual(checks.evaluate(self.api, True)["release"],action)
            self.apply.assert_called_with((0,8,1), "v0.8.1", "a"*64, 200)
        self.apply.side_effect = ValueError("sensitive")
        state = checks.evaluate(self.api, True)
        self.assertEqual(state["release"],"error")
        self.assertNotIn("sensitive", json.dumps(state))

    def test_independent_source_failure_and_redaction(self):
        self.gh.side_effect = ValueError("sensitive")
        state = checks.evaluate(self.api, True)
        self.assertEqual((state["release"],state["chrome"]), ("error","behind"))
        self.assertNotIn("sensitive", json.dumps(state))
        self.api.stable.side_effect = ValueError()
        self.assertEqual(checks.evaluate(self.api, False)["chrome"],"error")
        self.apply.assert_not_called()

    def test_gray_rollout(self):
        self.current.engine = self.api.stable.return_value[0]
        self.assertEqual(checks.evaluate(self.api,False)["chrome"],"rolling")
        self.current.engine = self.api.stable.return_value[1]
        self.assertEqual(checks.evaluate(self.api,False)["chrome"],"current")

    def test_bad_local_verification_never_runs_update(self):
        self.api.inspect_app.side_effect = ValueError()
        self.assertEqual(checks.evaluate(self.api, True)["release"],"error")
        self.gh.assert_not_called()
        self.apply.assert_not_called()


class AgentTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.addCleanup(patch.stopall)
        base = Path(tmp.name).resolve()
        self.root = base / "project"
        self.root.mkdir(mode=0o700)
        self.support = base / "support"
        self.agents = base / "agents"
        self.agents.mkdir(mode=0o700)
        patch.object(checks, "SUPPORT", self.support).start()
        patch.object(checks, "PLIST", self.agents/"fake.plist").start()
        self.launch = patch.object(checks, "launch", return_value=True).start()
        for rel in checks.dependencies(True):
            f = self.root / rel
            f.parent.mkdir(exist_ok=True,mode=0o700)
            f.write_text("fixture")
            f.chmod(0o600)
        self.support.mkdir(mode=0o700)

    def test_pin_stops_on_tampering_or_shared_write(self):
        digest = checks.pin(self.root, True)
        dep = self.root / "scripts/via_auto_update.py"
        dep.write_text("changed")
        self.assertNotEqual(digest, checks.pin(self.root, True))
        dep.parent.chmod(0o770)
        with self.assertRaises(ValueError):
            checks.pin(self.root, True)

    def test_job_bound_to_project_and_auto_opt_in(self):
        for auto in (False, True):
            checks.register(self.root, auto, checks.pin(self.root, auto))
            job = checks.registration(self.root)
            args = job["ProgramArguments"]
            self.assertEqual(args[:2], ["/usr/bin/python3","-IB"])
            self.assertEqual("--auto-install" in args, auto)
            self.assertIn(str(self.root), args)
            self.assertIn("StartCalendarInterval", job)
            self.assertNotIn("RunAtLoad", job)
            self.assertEqual(checks.PLIST.stat().st_mode & 0o777, 0o600)
            with self.assertRaises(ValueError):
                checks.registration(self.root / "other")
            checks.unregister(self.root)
            self.assertFalse(checks.PLIST.exists())

    def test_foreign_plist_and_symlink_untouched(self):
        original = self.root / "other"
        original.write_text("untouched")
        checks.PLIST.symlink_to(original)
        with self.assertRaises((OSError,ValueError)):
            checks.register(self.root, False, checks.pin(self.root, False))
        self.assertEqual(original.read_text(),"untouched")
        self.launch.assert_not_called()

    def test_failed_bootstrap_removes_own_plist(self):
        self.launch.return_value = False
        with self.assertRaises(ValueError):
            checks.register(self.root, False, checks.pin(self.root, False))
        self.assertFalse(checks.PLIST.exists())

    def test_modified_script_before_bootstrap(self):
        digest = checks.pin(self.root, False)
        (self.root / "scripts/via-update.py").write_text("modified")
        with self.assertRaises(ValueError):
            checks.register(self.root, False, digest)
        self.launch.assert_not_called()

    def test_scheduled_entry_and_changed_pin(self):
        checks.register(self.root, False, checks.pin(self.root, False))
        (self.root / "build").mkdir(mode=0o700)
        argv = checks.registration(self.root)["ProgramArguments"][2:]
        sample = {"chrome":"current", "release":"none", "automatic":False}
        with patch.dict(os.environ), patch.object(sys, "argv", argv), \
             patch.object(checks, "__file__", argv[0]), patch.object(checks, "policy") as policy, \
             patch.object(checks, "evaluate", return_value=sample) as evaluate, patch("builtins.print"), \
             patch.object(checks, "notification") as notify:
            self.assertEqual(checks.main(), 0)
            self.assertEqual(json.loads((self.support / "state.json").read_bytes()), sample)
            notify.assert_not_called()
            with patch.object(sys, "argv", argv + ["--auto-install"]), self.assertRaises(ValueError):
                checks.main()
            (self.root / "scripts/via-update.py").write_text("changed")
            with self.assertRaises(ValueError):
                checks.main()
            policy.assert_called_once_with(self.root, False)
            evaluate.assert_called_once_with(policy.return_value, False)

    def test_auto_registration_requires_distribution(self):
        (self.root / "build").mkdir(mode=0o700)
        path = self.root / "scripts" / checks.SCRIPT
        with patch.dict(os.environ), patch.object(sys, "argv", [str(path), "install", "--auto-install"]), \
             patch.object(checks, "__file__", str(path)), patch.object(checks, "policy") as policy:
            policy.return_value.inspect_app.return_value.distribution = False
            with self.assertRaises(ValueError):
                checks.main()
            self.launch.assert_not_called()
            self.assertFalse(checks.PLIST.exists())

    def test_state_is_private_and_atomic(self):
        checks.save({"release":"none"})
        checks.save({"release":"available"})
        path = self.support / "state.json"
        self.assertEqual(json.loads(path.read_text())["release"],"available")
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)


if __name__ == "__main__":
    unittest.main()
