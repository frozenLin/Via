#!/usr/bin/env python3
"""Check the signed ViaTest's menus and General pane in fresh offscreen profiles."""
import os
import sys
import time
from pathlib import Path
from unittest.mock import patch

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import via_login_probe as probe


def check(language, chromium, about, general, query):
    # Keep the probe's strict child environment. Only the quiet ViaTest process
    # gets a temporary preference, and the English case deliberately gets none.
    popen = probe.subprocess.Popen

    def launch(args, *, env, **kwargs):
        assert args[0] == probe.EXE and env["CRA_VIA_TEST_QUIET"] == "1"
        assert "CRA_VIA_TEST_LANGUAGE" not in env
        if language != "en":
            env = dict(env, CRA_VIA_TEST_LANGUAGE=language)
        return popen(args, env=env, **kwargs)

    with probe.workspace() as root, patch.object(probe.subprocess, "Popen", launch), probe.Browser(root) as app:
        locale = app.wait("chromium locale: ", 0)
        assert f"chromium locale: {chromium} " in locale, f"{language} Chromium UI locale"
        menus = app.debug("l10n menus via:", l10nMenus="via")
        assert f"language={language} titles=" in menus and about in menus, f"{language} app menu"

        # Mount Settings on its first tab and check that the old Sync switch is absent.
        for unavailable in ("Sync with iCloud", "The cra command"):
            removed = app.debug("settings search: ", settingsSearch=unavailable)
            assert " found 0" in removed, f"{language} unexpected match for {unavailable}"
        for term, page in (("Local agent", "agents"), ("AI and chat", "max")):
            found = app.debug("settings search: ", settingsSearch=term)
            assert f"first ai/{page} / {term}" in found, f"{language} missing {page}"
        # Use the translated query, then check the stable row identifier and actual window title.
        start = len(app.log())
        hit = app.debug("settings search: ", settingsSearch=query, pick=1)
        assert ", first general / Language" in hit, f"{language} Settings search"
        app.wait("settings search: showed general, lit Language", start)
        deadline = time.monotonic() + 6
        while "Language=shown" not in app.debug("settings rows via:", settingsRows="via", find="Language"):
            if time.monotonic() >= deadline:
                raise AssertionError(f"{language} missing language picker")
            time.sleep(.1)
        title = app.debug("settings title via:", settingsTitle="via")
        assert f"settings title via: {general}" in title, f"{language} General window title"
    print(f"PASS {language} · Chromium, menu, Settings search and General language row")


if __name__ == "__main__":
    os.umask(0o077)
    english = ("en", "en-US", "About Via", "General", "Language")
    check(*english)
    check("zh-Hans", "zh-CN", "关于 Via", "通用", "语言")
    check("zh-Hant", "zh-TW", "關於 Via", "一般", "語言")
    check(*english)
