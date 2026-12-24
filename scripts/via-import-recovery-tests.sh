#!/bin/bash
# Fault injection only in an isolated copy, never in the browser.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
source scripts/via-import-harness.sh
work="$(mktemp -d "${TMPDIR:-/tmp}/via-recovery-tests.XXXXXX")"
trap 'rm -rf "$work"' EXIT
arc="$work/Arc"
cp -R Tests/Fixtures/Arc "$arc"

inject_faults() {
  python3 -IB - <<'PY'
from pathlib import Path
file = Path("Sources/Cra/Services/Import/ArcImportBatch.swift")
code = file.read_text()
mode = "CommandLine.arguments[1]"
for point, fault in [
    ('try stage("archive.json", store.archive)', 'if MODE == "enospc" { throw POSIXError(.ENOSPC) }'),
    ('try install(staging, at: pending)', 'if MODE == "staging-interrupted" { _exit(77) }'),
    ('try install(staged, at: target)', '''
                    if name == "archive.json" {
                        if MODE == "publication-interrupted" { _exit(77) }
                        if ["publish-failure", "rollback-failure"].contains(MODE) { throw POSIXError(.EIO) }
                    }
                    '''),
    ('try install(backup, at: target)', '''
                    if name == "archive.json" {
                        if MODE == "recovery-interrupted" { _exit(77) }
                        if ["recovery-failure", "rollback-failure"].contains(MODE) { throw POSIXError(.EIO) }
                    }
                    '''),
    ('try install(pending, at: staging)\n        } catch', 'if MODE == "commit-interrupted" { _exit(77) }')
]:
    if code.count(point) != 1:
        raise SystemExit("Update the fixture injection point: " + point)
    code = code.replace(point, fault.strip().replace("MODE", mode) + "; " + point)
file.write_text(code)
PY
}

via_import_build "$work" Tests/ViaImportRecoveryTests.swift inject_faults
expect_status() {
  local status=0
  via_import_run "$work" "$arc" "$data" "$1" || status=$?
  if [ "$status" -ne "$2" ]; then
    echo "FAIL $1 expected $2, got $status" >&2
    exit 1
  fi
}
for test in enospc publish-failure save-interrupted staging-interrupted publication-interrupted \
            commit-interrupted recovery-interrupted recovery-failure rollback-failure recovery-link; do
  data="$work/$test"
  mkdir "$data"
  expect_status seed 0
  case "$test" in
    recovery-*) expect_status publication-interrupted 77 ;;
  esac
  case "$test" in
    *-interrupted) expect_status "$test" 77 ;;
    recovery-failure|rollback-failure) expect_status "$test" 78 ;;
    recovery-link)
      backup="$data/.arc-import-rollback/old-archive.json"
      mv "$backup" "$backup.saved"
      ln -s "$backup.saved" "$backup"
      expect_status inspect 78
      rm "$backup"
      mv "$backup.saved" "$backup"
      ;;
    *) expect_status "$test" 0 ;;
  esac
  expect_status inspect 0
  [[ ! -e "$data/.arc-import-rollback" && ! -e "$data/.arc-import-staging" ]]
  expect_status apply 0
  expect_status repeat 0
  echo "PASS $test, profile reopened, local data intact, retry idempotent"
done
diff -qr Tests/Fixtures/Arc "$arc"
