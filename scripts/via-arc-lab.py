#!/usr/bin/env python3
"""Rehearse an Arc import in a private disposable directory. Only aggregate results leave the lab."""
import argparse
from collections import Counter
from datetime import datetime
import json
import os
from pathlib import Path
import resource
import shutil
import sqlite3
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parents[1]
EPOCH = 978307200


def read(path):
    return json.loads(path.read_bytes())


def pairs(values):
    return dict(zip(values[::2], values[1::2]))


def date_matches(value, date):
    return value is None or abs(datetime.fromisoformat(date.replace("Z", "+00:00")).timestamp() - EPOCH - value) < 1


def audit(work, name, first_only=False, seeded=False):
    arc, data = work / "Arc", work / name
    source = read(arc / "StorableSidebar.json")["sidebar"]["containers"]
    main = max((c for c in source if "spaces" in c), key=lambda c: len(c.get("items", [])))
    raw = pairs(main["items"])
    doc, origins = read(data / "sidebar.json"), read(data / "arc-origins.json")
    items = {x["id"]: x for x in doc["items"]}
    spaces = {s["id"]: s for s in doc["spaces"]}
    mapping = origins["spaces"]
    errors, totals, by_space = Counter(), Counter(), []

    def check(label, ok):
        if not ok:
            errors[label] += 1

    def page(before, after):
        tab, saved = before["data"]["tab"], after["data"]["tab"]["_0"]
        check("address", tab["savedURL"] == saved["savedURL"] == saved["url"])
        check("pageTitle", (tab.get("savedTitle") or "") == saved.get("savedTitle", ""))
        check("customTitle", before.get("title") == after.get("title"))

    seen = set()

    def tree(ids, parent, kind):
        local = items[parent]["children"]
        check("children", len(ids) == len(local))
        for source_id, dest in zip(ids, local):
            src, out = raw[source_id], items[dest]
            seen.add(dest)
            check("identityAndOrder", origins["items"].get(parent + ":" + source_id) == dest)
            check("parent", out["parentID"] == parent)
            d = src["data"]
            if "tab" in d:
                page(src, out)
                counts[kind] += 1
                check("unread", bool(src.get("isUnread")) == out["isUnread"])
                check("muted", (d["tab"].get("savedMuteStatus") == "muted") == out["data"]["tab"]["_0"]["muted"])
            else:
                split = "splitView" in d or "tabGroup" in d
                key = "split" if split else "folder"
                check("kind", key in out["data"])
                check("label", (src.get("title") or (None if split else "Folder")) == out.get("title"))
                counts[key] += 1
                tree(src.get("childrenIds", []), dest, kind)
                if split:
                    continue
            check("createdAt", date_matches(src.get("createdAt"), out["createdAt"]))

    chosen = list(pairs(main["spaces"]).items())
    if first_only:
        chosen = chosen[:1]
    check("spaceOrder", [mapping.get(k) for k, _ in chosen] == [i for i in doc["spaceOrder"] if i in mapping.values()])
    check("spaces", len(spaces) == len(chosen) + int(seeded) and len(mapping) == len(chosen))
    roots = set()
    for key, src in chosen:
        dst = spaces[mapping[key]]
        check("spaceTitle", (src.get("title") or "Space") == dst["title"])
        profile = src.get("profile", {})
        folder = profile.get("custom", {}).get("_0", {}).get("directoryBasename")
        check("profile", dst.get("profileID") == origins["profiles"].get(folder) and
              (folder is None or folder in origins["profiles"]))
        counts = Counter()
        for item in raw.values():
            top = item["data"].get("itemContainer", {}).get("containerType", {}).get("topApps")
            if top and top.get("_0") == profile:
                root = dst["favoritesContainerID"]
                if root not in roots:
                    tree(item["childrenIds"], root, "favorites")
                    roots.add(root)
        containers = pairs(src["containerIDs"])
        for name, target in [("pinned", "pinnedContainerID"), ("unpinned", "todayContainerID")]:
            tree(raw.get(containers.get(name), {}).get("childrenIds", []), dst[target], name)
        totals.update(counts)
        by_space.append(dict(counts))
    extra = [x for k, x in items.items() if k not in seen and "container" not in x["data"]]
    check("extraItems", len(extra) == int(seeded))
    if seeded:
        seed = read(work / "before" / "sidebar.json")
        check("localTab", [x for x in seed["items"] if "tab" in x["data"]] == extra)

    archive = arc / "StorableArchiveItems.json"
    rows = [e for e in read(archive)["items"] if isinstance(e, dict)] if archive.exists() else []
    saved = read(data / "archive.json") if (data / "archive.json").exists() else []
    entries = {x["item"]["id"]: x for x in saved}
    checked = set()
    for row in sorted(rows, key=lambda r: r["archivedAt"], reverse=True):
        src = row["sidebarItem"]
        source = row.get("source", {})
        sid = source.get("space", {}).get("_0")
        if first_only and sid not in mapping:
            continue
        url = src["data"].get("tab", {}).get("savedURL")
        if not url:
            totals["missingArchiveURL"] += 1
            continue
        if src["id"] in checked:
            totals["duplicateArchiveID"] += 1
            continue
        checked.add(src["id"])
        entry = entries.get(origins.get("archives", {}).get(src["id"]))
        if not entry:
            errors["missingArchive"] += 1
            continue
        page(src, entry["item"])
        check("archiveSpace", entry.get("sourceSpaceID") == mapping.get(sid))
        check("archiveReason", entry["reason"] == ("auto" if row.get("reason") == "auto" else "manual"))
        check("archiveDate", date_matches(row.get("archivedAt"), entry["archivedAt"]))
        check("littleArc", bool(entry.get("fromLittleWindow")) == ("littleArc" in source))
        totals["archive"] += 1
        if "littleArc" in source:
            totals["littleArc"] += 1
        if url.startswith(("file:", "arc:")):
            totals["fileReferences" if url.startswith("file:") else "arcReferences"] += 1
    check("archiveCount", len(entries) == len(saved) == len(checked))
    times = [entry["archivedAt"] for entry in saved]
    check("archiveOrder", times == sorted(times, reverse=True))
    if not first_only:
        settings = read(data / "settings.json")
        routing, windows = arc / "StorableLinkRouting.json", arc / "StorableWindows.json"
        if windows.exists():
            width = read(windows).get("sidebarViewPreferences", {}).get("sidebarWidth")
            if width is not None:
                check("sidebarWidth", read(data / "windows.json")["sidebarWidth"] == max(164, min(width, 500)))
        if routing.exists():
            preferences = read(routing)

            def route(source, target):
                target_id = next((uid for sid, uid in mapping.items() if sid in json.dumps(source)), None)
                mode = "littleWindow" if "littleArc" in source else "space" if target_id else "mostRecentSpace"
                check("routeDestination", mode in target and (not target_id or target_id in json.dumps(target)))

            if preferences.get("defaultDestination"):
                route(preferences["defaultDestination"], settings["defaultLinkDestination"])
            rules = preferences.get("rules", [])
            check("routes", len(rules) == len(settings.get("linkRoutes", [])))
            for rule, result in zip(rules, settings.get("linkRoutes", [])):
                match = rule["sourceComponents"][0]["componentType"]["urlMatch"]
                check("match", result["text"] == match["_1"] and result["match"] == ("equals" if "matches" in match["_0"] else "contains"))
                route(rule["destination"], result["destination"])
                totals["routes"] += 1
    return {"spaces": by_space, "totals": dict(totals), "differences": dict(errors)}


def history(work, index, folder):
    # SQLite is free to recover a journal here, never on the snapshot or original.
    with tempfile.TemporaryDirectory(dir=work) as temp:
        for file in (work / "Arc" / "User Data" / folder).glob("History*"):
            shutil.copyfile(file, Path(temp) / file.name)
        fields = "url,title,visit_count,typed_count,last_visit_time"
        before = sqlite3.connect(Path(temp) / "History")
        after = sqlite3.connect(work / f"pages-{index}.sqlite")
        try:
            total = before.execute("SELECT count(*) FROM urls").fetchone()[0]
            src = Counter(before.execute(f"SELECT {fields} FROM urls WHERE hidden=0 AND visit_count>0 AND last_visit_time>0"))
            dst = Counter(after.execute(f"SELECT {fields} FROM pages"))
            web = sum(n for (url, *_), n in src.items() if url.lower().startswith(("https://", "http://")))
            return {"source": total, "eligible": sum(src.values()), "staged": sum(dst.values()), "webCandidates": web,
                    "differences": sum((src - dst).values()) + sum((dst - src).values())}
        finally:
            before.close()
            after.close()


def run(*args, cwd=REPO):
    return subprocess.run(args, cwd=cwd, capture_output=True, check=True, timeout=480).stdout


def rehearse(work, folders):
    def probe(name, *commands):
        store = work / name
        store.mkdir(exist_ok=True)
        output = run("/bin/bash", "-ec", 'source scripts/via-import-harness.sh; via_import_run "$@"',
                     "lab", work, work / "Arc", store, *commands)
        metrics = json.loads(output)
        return {k: int(metrics[k]) for k in ("spaces", "tabs", "folders", "archive", "milliseconds", "planned", "archiveSkipped",
                                               "spaceThemes", "spaceIcons", "folderIcons", "habits") if k in metrics}

    report = {"first": probe("clean", "apply")}
    report["appearanceAndSettings"] = probe("clean", "check")
    report["clean"] = audit(work, "clean")
    origins = read(work / "clean/arc-origins.json")
    report["retry"] = probe("clean", "apply")
    report["stableIDs"] = origins == read(work / "clean/arc-origins.json")
    report["reopened"] = audit(work, "clean")
    # P5 knew spaces and profiles only. In particular the current profile may
    # already contain shared favorites when the unscoped list is empty.
    legacy = work / "legacy"
    shutil.copytree(work / "clean", legacy)
    old = {k: origins[k] for k in ("spaces", "profiles")}
    (legacy / "arc-origins.json").write_text(json.dumps(old))
    report["legacyRetry"] = probe("legacy", "apply")
    report["legacy"] = audit(work, "legacy")
    probe("before", "seed")
    shutil.copytree(work / "before", work / "incremental")
    probe("incremental", "apply", "0")
    report["partial"] = audit(work, "incremental", len(origins["spaces"]) > 1, True)
    report["added"] = probe("incremental", "apply")
    probe("incremental", "check")
    report["incremental"] = audit(work, "incremental", seeded=True)
    if folders:
        probe("clean", "history", *folders)
    report["history"] = [history(work, i, folder) for i, folder in enumerate(folders)]
    policy = """(version 1)(allow default)(deny network*)
      (deny file-read* (subpath (param "LIB")) (subpath (param "ARC")))
      (deny file-write* (require-not (subpath (param "DRILL"))))"""
    run("/usr/bin/sandbox-exec", "-D", f"DRILL={work / 'drill'}", "-D", f"ARC={work / 'Arc'}",
        "-D", f"LIB={Path.home() / 'Library'}", "-p", policy, work / "rollback", cwd=work)
    report["encryptedRoundTrip"] = True
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--preferences", type=Path)
    parser.add_argument("--history", action="append", default=[])
    args = parser.parse_args()
    os.umask(0o077)
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    tmp = Path(run("/usr/bin/getconf", "DARWIN_USER_TEMP_DIR").decode().strip()).resolve(strict=True)
    with tempfile.TemporaryDirectory(dir=tmp, prefix="via-arc-") as folder:
        work = Path(folder)
        run("/bin/bash", "-ec", 'source scripts/via-import-harness.sh; via_import_build "$@"',
            "lab", work, REPO / "Tests/ViaArcLab.swift")
        run("/usr/bin/xcrun", "swiftc", "-parse-as-library", "scripts/via-recovery.swift", "-D",
            "VIA_RECOVERY_TESTS", "Tests/ViaArcRollback.swift", "-o", work / "rollback")
        inputs = ["--source", args.source, "--output", work / "Arc"]
        if args.preferences:
            inputs.extend(["--preferences", args.preferences])
        folders = sorted(set(args.history))
        for folder in folders:
            inputs.extend(["--history", folder])

        def snapshot(command):
            run(sys.executable, "-IB", "scripts/via-arc-snapshot.py", command, *inputs)

        snapshot("create")
        try:
            report = rehearse(work, folders)
        finally:
            snapshot("verify")
        report["verified"] = True
    print(json.dumps(report, sort_keys=True))
    return (report["first"]["planned"] != report["first"]["tabs"] or not report["stableIDs"]
            or any(report[step][k] for step in ("retry", "legacyRetry") for k in ("tabs", "folders", "archive"))
            or any(report[k]["differences"] for k in ("clean", "partial", "incremental", "reopened", "legacy"))
            or any(row["differences"] for row in report["history"]))


if __name__ == "__main__":
    try:
        sys.exit(int(main()))
    except Exception as exc:
        stage = "subprocess" if isinstance(exc, subprocess.SubprocessError) else "audit"
        sys.exit(f"Arc lab failed during {stage}. No personal details printed. Check source and toolchain.")
