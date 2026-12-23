#!/bin/bash
# Exercise production import paths with a disposable test bundle and a synthetic profile.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
tmp="$(mktemp -d "${TMPDIR:-/tmp}/via-import.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
source scripts/harness-cracore.sh
contents="$tmp/ImportChecks.app/Contents"
mkdir -p "$contents/MacOS" "$tmp/home" "$tmp/data"
cat >"$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.leyontech.via.test</string>
<key>CFBundleExecutable</key><string>ImportChecks</string>
</dict></plist>
PLIST
xcrun swiftc -swift-version 5 -parse-as-library "${CRACORE[@]}" Sources/Cra/Perf/Perf.swift \
  Sources/Cra/Services/Import/*.swift Sources/Cra/Services/NativeMessagingHosts.swift \
  Sources/Cra/Services/{SidebarStore,SidebarIntegrity,Persistence,FaviconCache,CraLog,Scheduler}.swift \
  Tests/Support/LegacyLiveFolderResults.swift Tests/ViaImportPrivacyTests.swift -o "$contents/MacOS/ImportChecks"
env -i PATH="$PATH" HOME="$tmp/home" CFFIXED_USER_HOME="$tmp/home" TMPDIR="$tmp/" \
  CRA_ARC_DIR="$tmp/Arc" CRA_DIA_DIR="$tmp/Dia" CRA_DATA_DIR="$tmp/data" "$contents/MacOS/ImportChecks" "$tmp/data"
