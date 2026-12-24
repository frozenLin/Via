#!/bin/bash
# Used by synthetic tests and Migration Lab on isolated copies only.
# Copy the store build into a fresh private directory;
# fault injection must never reach production or another concurrent build.
via_import_build() (
  set -euo pipefail
  umask 077
  local work test contents
  work="$(cd "$1" && pwd -P)"
  test="$2"
  contents="$work/ImportChecks.app/Contents"
  mkdir "$work"/{src,tmp,home}
  mkdir -p "$work/src"/{Packages/CraCore,Sources,Tests,scripts} "$contents/MacOS"
  cp -R Packages/CraCore/Sources "$work/src/Packages/CraCore/"
  cp -R Sources/Cra "$work/src/Sources/"
  cp -R Tests/Support "$work/src/Tests/"
  cp "$test" "$work/src/Tests/StoreTests.swift"
  cp scripts/harness-cracore.sh "$work/src/scripts/"
  # Keep the compiler inputs in sync with test-store.sh, without running its test driver.
  sed -n '/^source scripts\/harness-cracore.sh/,/Tests\/StoreTests.swift/p' scripts/test-store.sh > "$work/src/build.sh"
  cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.leyontech.via.test</string>
<key>CFBundleExecutable</key><string>store-tests</string>
</dict></plist>
PLIST
  cd "$work/src"
  if [[ $# -eq 3 ]]; then "$3"; fi
  env -i PATH="$PATH" HOME="$work/home" TMPDIR="$work/tmp/" TEST_DIR="$contents/MacOS" \
    CLANG_MODULE_CACHE_PATH="$work/tmp/modules" CRA_SWIFTC_JOBS="${CRA_SWIFTC_JOBS:-3}" \
    /bin/bash -euo pipefail build.sh
  test -x "$contents/MacOS/store-tests"
)

via_import_run() (
  set -euo pipefail
  umask 077
  local work arc data policy
  work="$(cd "$1" && pwd -P)"
  arc="$(cd "$2" && pwd -P)"
  data="$(cd "$3" && pwd -P)"
  shift 3
  [[ "$arc" = "$work/"* && "$data" = "$work/"* && "$arc/" != "$data/"* && "$data/" != "$arc/"* ]] || exit 2
  cd "$work"
  policy='(version 1)(allow default)
    (deny network*)
    (deny file-read* (subpath (param "LIB"))
      (require-all (subpath (param "USER")) (require-not (subpath (param "WORK")))))
    (deny file-write* (require-not (subpath (param "WORK"))) (subpath (param "ARC")))'
  exec env -i PATH=/usr/bin:/bin HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp/" \
    CRA_AGENT_CONFIG_HOME="$work/home" CRA_ARC_DIR="$arc" CRA_DIA_DIR="$work/home/no-dia" CRA_DATA_DIR="$data" \
    /usr/bin/sandbox-exec -D "USER=$HOME" -D "WORK=$work" -D "LIB=$HOME/Library" -D "ARC=$arc" -p "$policy" \
    "$work/ImportChecks.app/Contents/MacOS/store-tests" "$@"
)
