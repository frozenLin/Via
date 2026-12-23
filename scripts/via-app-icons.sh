#!/bin/bash
# Generate only in staging. The engine receipt covers the original resources/AppIcon.icns.
set -euo pipefail
out="$(cd "${1:?usage: via-app-icons.sh STAGED_RESOURCES}" && pwd -P)"
cd "$(dirname "$0")/.."
if [[ "$out" == "$(pwd -P)/resources" || -d "$out/../_CodeSignature" || -L "$out/app-icons" || -L "$out/brand" ]]; then
  echo "Via icons require an unsigned staging directory." >&2
  exit 1
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/via-icons.XXXXXX")"
trap 'rm -rf "$work"' EXIT
xcrun swiftc -j 2 -parse-as-library Packages/CraCore/Sources/CraCore/ViaAppIcon.swift scripts/via-app-icons.swift -o "$work/render"
mkdir "$work/AppIcon.iconset"
"$work/render" "$work"
iconutil -c icns "$work/AppIcon.iconset" -o "$work/AppIcon.icns"
mkdir -p "$out/app-icons" "$out/brand"
mv -f "$work"/via-mark*.png "$out/brand/"
mv -f "$work"/via-*.png "$out/app-icons/"
mv -f "$work/AppIcon.icns" "$out/AppIcon.icns"
