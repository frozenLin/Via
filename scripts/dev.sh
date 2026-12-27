#!/bin/bash
# Dev loop: debug build into build/CraDev.app, launch it, and rebuild + relaunch on
# every save under Sources/, Packages/CraCore/Sources/ or resources/.
#   scripts/dev.sh           watch and relaunch (Ctrl-C quits the app too)
#   scripts/dev.sh --once    build and launch once, logs in this terminal
#   scripts/dev.sh --bundle  build build/CraDev.app and stop, without launching it
#   VIA_BUILD=local|test VIA_ENGINE=source CHROMIUM_ROOT=<checkout> scripts/dev.sh --bundle
#   For a running Via, --stage builds and verifies a fresh private bundle without installing it.
#   VIA_DISTRIBUTION=1 requires local, source, --stage and a Developer ID Application identity.
#   See docs/Via/RELEASE.md. Building never submits anything for notarization.
#   VIA_ENGINE=compat explicitly selects the pinned P2 engine for transition testing.
#   CRA_DATA_DIR=<dir> scripts/dev.sh    use another profile (default build/dev-data)
#   CRA_DEV_BIN=<dir>        take Cra, CraPluginHost and libCraDockTile.dylib
#                            from <dir> instead of compiling, and the engine from CRA_ENGINE_FRAMEWORKS
#                            without fetching it (scripts/test-dev-app.sh)
# CraDev is its own app (executable name, bundle id, profile), so it runs next to the
# installed Cra, `killall Cra` elsewhere leaves it alone, and it never claims cra:// or
# http links. The engine is Chrome's framework with Cra's layer (vendor/engine, scripts/fetch-engine.sh), whose helpers
# come with it, as in scripts/build.sh; it is copied and signed when its pinned source changes, and ordinary rebuilds
# swap the Cra binaries, in a separate SwiftPM scratch dir so parallel `scripts/build.sh` runs don't collide.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
NAME=CraDev
IDENTIFIER=dk.kildahl.cra.dev
CONFIG=debug
VERSION=0.0.0-dev
BUILD_NUMBER=0
TIMESTAMP=--timestamp=none
APP_ENTITLEMENTS=resources/Cra.entitlements
if [[ "${CRA_MIA_DEV:-}" == 1 ]]; then
  NAME=Mia
  IDENTIFIER=com.leyontech.mia.dev
fi
case "${VIA_BUILD:-}" in
  local) NAME=Via; IDENTIFIER=com.leyontech.via ;;
  test) NAME=ViaTest; IDENTIFIER=com.leyontech.via.test ;;
  "") ;;
  *) echo "VIA_BUILD must be local or test" >&2; exit 2 ;;
esac
if [ -n "${VIA_DISTRIBUTION:-}" ]; then
  if [ "$VIA_DISTRIBUTION" != 1 ] || [ "${VIA_BUILD:-}" != local ] ||
     [ "${VIA_ENGINE:-}" != source ] || [ "${1:-}" != --stage ]; then
    echo "Distribution requires VIA_DISTRIBUTION=1, local, source and --stage." >&2
    exit 2
  fi
  CONFIG=release
  TIMESTAMP=--timestamp
elif [ -n "${VIA_PASSKEYS_PROFILE:-}" ]; then
  echo "A Via Passkeys profile requires an explicit distribution build." >&2
  exit 2
fi
if [ -n "${VIA_BUILD:-}" ]; then
  VERSION=0.13.0
  BUILD_NUMBER=16
  : "${VIA_SIGN_IDENTITY:?Select an Apple signing identity by certificate fingerprint}"
  SIGN_IDENTITY="$VIA_SIGN_IDENTITY"
  unset VIA_SIGN_IDENTITY
  export CRA_FULL_MODULE=1
  case "${1:-}" in
    --bundle) ;;
    --stage) [ "$VIA_BUILD" = local ] || { echo "Only Via supports staging" >&2; exit 2; } ;;
    *) echo "Use --bundle to build Via" >&2; exit 2 ;;
  esac
  if [ -n "${CRA_DEV_BIN:-}${CRA_ENGINE_FRAMEWORKS:-}" ]; then
    echo "Via requires its own Swift build and engine selection." >&2; exit 2
  fi
  case "${VIA_ENGINE:-}" in
    source)
      : "${CHROMIUM_ROOT:?Set CHROMIUM_ROOT to the checkout used for this product}"
      ENGINE_OUT="$(python3 -I engine/chromium/via_engine.py locate)"
      export CRA_ENGINE_FRAMEWORKS="$ENGINE_OUT/Cra.app/Contents/Frameworks" ;;
    compat)
      if [ -n "${ENGINE_URL:-}${ENGINE_DIR:-}${ENGINE_RELEASE:-}${ENGINE_VERSION:-}${ENGINE_CPU:-}" ]; then
        echo "Via compatibility mode only accepts its pinned P2 engine." >&2; exit 2
      fi ;;
    *) echo "Set VIA_ENGINE=source or explicitly select VIA_ENGINE=compat for P2 regression." >&2; exit 2 ;;
  esac
elif [ -n "${VIA_ENGINE:-}" ]; then
  echo "VIA_ENGINE requires VIA_BUILD=local or test" >&2; exit 2
fi
APP="$ROOT/build/$NAME.app"
export CRA_DATA_DIR="${CRA_DATA_DIR:-$ROOT/build/dev-data}"
PB=/usr/libexec/PlistBuddy
PID=""
MODE="${1:-}"

# Package.swift reads it: Chrome's framework, whose helpers come inside it.
export CRA_ENGINE_FRAMEWORKS="${CRA_ENGINE_FRAMEWORKS:-$ROOT/vendor/engine}"
FW_NAME="Cra Framework"
FW_SRC="$CRA_ENGINE_FRAMEWORKS/$FW_NAME.framework"
ENGINE_SOURCE="$CRA_ENGINE_FRAMEWORKS/.cra-source"
SCRATCH="$ROOT/.build/dev-engine"
if [ "${VIA_ENGINE:-}" = source ]; then
  ENGINE_SOURCE="$ENGINE_OUT/via-engine.json"
  SCRATCH="$ROOT/.build/dev-engine-source"
fi
FETCH=scripts/fetch-engine.sh
STAMP="$SCRATCH/.dev-stamp"
FW="$APP/Contents/Frameworks/$FW_NAME.framework"

sign_app() {
  if [ -n "${VIA_BUILD:-}" ]; then
    codesign --force --sign "$SIGN_IDENTITY" --options runtime "$TIMESTAMP" "$@"
  else
    codesign --force --sign - "$@"
  fi
}

# A helper, ad-hoc signed with the entitlements a release gives it (scripts/helper-entitlements.sh, #1793).
sign_helper() {
  local ent
  ent="$(scripts/helper-entitlements.sh "$1")"
  if [ -n "$ent" ]; then sign_app --entitlements "$ent" "$1"; else sign_app "$1"; fi
}

bootstrap() {
  echo "Creating $APP with the current engine and Sparkle builds..."
  rm -rf "$APP" || return 1
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" || return 1
  sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" resources/Info.plist > "$APP/Contents/Info.plist"
  $PB -c "Set :CFBundleExecutable $NAME" -c "Set :CFBundleIdentifier $IDENTIFIER" \
      -c "Set :CFBundleName $NAME" -c "Set :CFBundleDisplayName $NAME" \
      -c "Delete :CFBundleURLTypes" -c "Delete :CFBundleDocumentTypes" \
      -c "Delete :UTExportedTypeDeclarations" "$APP/Contents/Info.plist" || return 1
  $PB -c "Delete :SUFeedURL" "$APP/Contents/Info.plist" || return 1
  echo -n "APPL????" > "$APP/Contents/PkgInfo"
  [ -f resources/AppIcon.icns ] && cp resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  cp -cRp "$FW_SRC" "$FW" 2>/dev/null || ditto "$FW_SRC" "$FW" || return 1
  if [ -n "${VIA_BUILD:-}" ]; then
    if [ "$VIA_ENGINE" = source ]; then
      python3 -I engine/chromium/via_engine.py copy "$FW" || return 1
    else
      python3 -I scripts/via-framework.py "$APP" || return 1
    fi
    "$PB" -c "Add :ViaEngineMode string $VIA_ENGINE" "$APP/Contents/Info.plist" || return 1
    python3 -IB scripts/via-browser-brand.py "$APP" || return 1
    "$PB" -c "Delete :OSAScriptingDefinition" -c "Set :NSAppleScriptEnabled false" "$APP/Contents/Info.plist" || return 1
    "$PB" -c "Set :NSAppDataUsageDescription Via reads the browser data you choose to import, including spaces, tabs and bookmarks." \
          -c "Set :NSBluetoothAlwaysUsageDescription Websites can ask Via to connect to nearby Bluetooth devices." \
          "$APP/Contents/Info.plist" || return 1
    for key in SUPublicEDKey SUEnableAutomaticChecks SUAutomaticallyUpdate SUScheduledCheckInterval; do
      "$PB" -c "Delete :$key" "$APP/Contents/Info.plist" || return 1
    done
    if [ "$CONFIG" = release ]; then
      VIA_SIGN_IDENTITY="$SIGN_IDENTITY" python3 -I scripts/via-release.py prepare "$APP" || return 1
      APP_ENTITLEMENTS="$STAGE/Via.entitlements"
    fi
  fi
  # As scripts/build.sh: Chrome's helpers take Cra's .icns, not Chromium's icon from their asset catalog, and are
  # signed before the framework. Libraries is a symlink into Versions/<version>, hence the slash.
  for helper in "$FW/Versions/"*/Helpers/*.app; do
    if [ -n "${VIA_BUILD:-}" ]; then
      local label="${helper##*/}"
      label="${label%.app}"
      "$PB" -c "Set :CFBundleName ${label/Cra/$NAME}" -c "Set :CFBundleDisplayName ${label/Cra/$NAME}" "$helper/Contents/Info.plist" || return 1
    fi
    rm -f "$helper/Contents/Resources/Assets.car"
    $PB -c "Delete :CFBundleIconName" "$helper/Contents/Info.plist" 2>/dev/null || true
  done
  while IFS= read -r -d '' lib; do
    sign_app "$lib" || return 1
  done < <(find "$FW/Libraries/" -name '*.dylib' -print0)
  for h in "$FW"/Versions/Current/Helpers/*; do
    case "$h" in
      *.app) sign_helper "$h" || return 1 ;;
      *) sign_app "$h" || return 1 ;;
    esac
  done
  sign_app "$FW" || return 1
  cp -cRp "$ROOT/vendor/sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework" 2>/dev/null || \
    ditto "$ROOT/vendor/sparkle/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework" || return 1
  local sparkle="$APP/Contents/Frameworks/Sparkle.framework"
  rm -rf "$sparkle/Versions/B/XPCServices" "$sparkle/XPCServices"
  sign_app "$sparkle/Versions/B/Autoupdate" || return 1
  sign_app "$sparkle/Versions/B/Updater.app" || return 1
  sign_app "$sparkle" || return 1
  cp "$ENGINE_SOURCE" "$APP/Contents/Resources/engine-source" || return 1
  cp "$ROOT/vendor/sparkle/VERSION" "$APP/Contents/Resources/sparkle-version" || return 1
}

# A separately launched CraDev (or a second watch process) must be quit before its
# bundle is changed. Match helper names too: they may briefly outlive the main app.
dev_app_running() {
  # A staging run never touches an installed application, even at the end of the build.
  if [ "${VIA_BUILD:-}" = local ] && [ "$MODE" = --stage ]; then return 1; fi
  ps -axo comm= | awk -F/ -v name="$NAME" \
    '$NF == name || index($NF, name " Helper") == 1 { found = 1 } END { exit !found }'
}

# The engine and the bundle need rebuilding: a missing piece, or another engine or Sparkle than the bundle has.
needs_bootstrap() {
  [ -f "$FW/$FW_NAME" ] && [ -d "$APP/Contents/Frameworks/Sparkle.framework" ] || return 0
  cmp -s "$ENGINE_SOURCE" "$APP/Contents/Resources/engine-source" || return 0
  cmp -s "$ROOT/vendor/sparkle/VERSION" "$APP/Contents/Resources/sparkle-version" || return 0
  return 1
}

# Compile while the current app is usable, then stop it before changing its bundle.
build() {
  mkdir -p "$SCRATCH"
  touch "$STAMP"
  local bin
  if [ -n "${CRA_DEV_BIN:-}" ]; then
    bin="$CRA_DEV_BIN"
  else
    if [ "${VIA_ENGINE:-}" != source ]; then "$FETCH" >/dev/null || return 1; fi
    scripts/fetch-sparkle.sh >/dev/null || return 1
    # Linked like build.sh, so CraDev records this Mac's SDK and gets its windows (#876).
    source scripts/swift-sdk-args.sh
    source scripts/slim-app-module.sh; slim_app_module
    swift build -c "$CONFIG" --disable-index-store --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}" || return 1
    source scripts/swift-bin-path.sh
    bin="$(swift_bin_path -c "$CONFIG" --disable-index-store --scratch-path "$SCRATCH" "${SWIFT_SDK_ARGS[@]}")" || return 1
  fi
  stop
  for _ in $(seq 20); do dev_app_running || break; sleep 0.1; done
  if dev_app_running; then
    echo "Quit the separately running $NAME before rebuilding its app bundle." >&2
    return 1
  fi
  if [ -n "${VIA_BUILD:-}" ] || needs_bootstrap; then bootstrap || return 1; fi
  cp "$bin/Cra" "$APP/Contents/MacOS/$NAME" || return 1
  cp "$bin/CraPluginHost" "$APP/Contents/MacOS/CraPluginHost" || return 1
  # The Dock tile plug-in Info.plist names (NSDockTilePlugIn), as scripts/build.sh puts it together.
  local dock="$APP/Contents/PlugIns/CraDockTile.docktileplugin"
  mkdir -p "$dock/Contents/MacOS"
  cp "$bin/libCraDockTile.dylib" "$dock/Contents/MacOS/CraDockTile" || return 1
  sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" resources/DockTile-Info.plist > "$dock/Contents/Info.plist"
  scripts/pinch-helper.sh "$bin/CraPinchHelper" "$APP" "$VERSION" "$BUILD_NUMBER" || return 1
  if [ "$CONFIG" = release ]; then
    local binaries=("$APP/Contents/MacOS/$NAME" "$APP/Contents/MacOS/CraPluginHost"
      "$APP/Contents/Helpers/CraPinchHelper.app/Contents/MacOS/CraPinchHelper" "$dock/Contents/MacOS/CraDockTile")
    scripts/strip-release-binaries.sh "$STAGE/dSYMs" --exec "${binaries[0]}" --exec "${binaries[1]}" \
      --exec "${binaries[2]}" --dylib "${binaries[3]}" || return 1
    scripts/check-load-paths.sh --strip "${binaries[@]}" || return 1
  fi
  sign_app "$APP/Contents/MacOS/CraPluginHost" || return 1
  sign_app "$dock" || return 1
  sign_app "$APP/Contents/Helpers/CraPinchHelper.app" || return 1
  [ -z "${VIA_BUILD:-}" ] && [ -f resources/Cra.sdef ] && cp resources/Cra.sdef "$APP/Contents/Resources/Cra.sdef"
  # The composed icons' bundles in app-icons, and the pictures of those without a committed one, are built by
  # scripts/compile-layered-app-icons.sh, not kept in resources (#1399): the copy from resources leaves them be, and
  # they are copied in after it, compiled the first time and when the icons change. Without them most of
  # Settings ▸ Icon's pairs have no picture in CraDev. Skipped on made-up binaries (scripts/test-dev-app.sh), and a
  # Mac that can't compile them still gets its CraDev.
  local layered=""
  if [ -z "${CRA_DEV_BIN:-}" ] && [ -d resources/app-icons ]; then
    layered="$(scripts/layered-app-icons.sh)" ||
      { echo "dev.sh: the composed icons weren't built; Settings ▸ Icon has the committed ones only" >&2; layered=""; }
  fi
  local built=(--exclude '*.prefPane') id
  for id in $(python3 scripts/make-layered-app-icons.py --list); do
    if [ -e "resources/app-icons/$id.png" ]; then built+=(--exclude "/$id-glass.png"); else built+=(--exclude "/$id.png"); fi
  done
  for d in web brand blocklist browsers app-icons licenses fonts live-folder-plugins l10n mia; do
    if [ "$d" = brand ] && [ -n "${VIA_BUILD:-}" ]; then continue; fi
    if [ -d "resources/$d" ]; then
      if [ "$d" = app-icons ]; then
        rsync -a --delete "${built[@]}" "resources/$d/" "$APP/Contents/Resources/$d/" || return 1
        if [ -n "$layered" ]; then
          rsync -a "$layered/" "$APP/Contents/Resources/$d/" || return 1
        fi
      else
        rsync -a --delete "resources/$d/" "$APP/Contents/Resources/$d/" || return 1
      fi
    fi
  done
  if [ -n "${VIA_BUILD:-}" ]; then
    python3 -IB scripts/via-markdown-assets.py "$APP/Contents/Resources/mia" || return 1
    scripts/via-app-icons.sh "$APP/Contents/Resources" || return 1
    local notices="$APP/Contents/Resources/licenses"
    cp LICENSE "$notices/Upstream-MIT.txt" || return 1
    if [ "$VIA_ENGINE" = source ]; then
      cp "$CHROMIUM_ROOT/src/LICENSE" "$notices/Chromium.txt" || return 1
      cp "$ENGINE_OUT/gen/components/resources/about_credits.html" "$notices/Chromium-Credits.html" || return 1
    fi
  fi
  sign_app --entitlements "$APP_ENTITLEMENTS" "$APP" || return 1
  if [ -n "${VIA_BUILD:-}" ]; then codesign --verify --deep --strict "$APP"; fi
}

stop() {
  [ -n "$PID" ] || return 0
  if kill -0 "$PID" 2>/dev/null; then
    kill -TERM "$PID" 2>/dev/null || true
    for _ in $(seq 50); do kill -0 "$PID" 2>/dev/null || break; sleep 0.1; done
    kill -KILL "$PID" 2>/dev/null || true
  fi
  wait "$PID" 2>/dev/null || true
  PID=""
}

launch() {
  "$APP/Contents/MacOS/$NAME" &
  PID=$!
  echo "▶ $NAME running (pid $PID, profile $CRA_DATA_DIR)"
}

changed() {
  [ "$FETCH" -nt "$STAMP" ] || [ scripts/fetch-sparkle.sh -nt "$STAMP" ] || \
  [ -n "$(find Sources Packages/CraCore/Sources resources Package.swift -newer "$STAMP" -type f \
          \( -name '*.swift' -o -name '*.m' -o -name '*.mm' -o -name '*.h' -o -path 'resources/*' \) \
          -print -quit 2>/dev/null)" ]
}

trap 'stop; exit 0' INT TERM
trap stop EXIT

if dev_app_running; then
  echo "Quit the separately running $NAME before rebuilding its app bundle." >&2
  exit 1
fi
if [ -n "${VIA_BUILD:-}" ]; then
  # Build on the destination volume. Keep the previous app intact through compilation and signing.
  umask 077
  mkdir -p "$ROOT/build"
  FINAL_APP="$APP"
  STAGE="$(mktemp -d "$ROOT/build/.via-stage.XXXXXX")"
  trap 'rm -rf "$STAGE"' EXIT
  APP="$STAGE/$NAME.app"
  FW="$APP/Contents/Frameworks/$FW_NAME.framework"
  if [ "$CONFIG" = release ]; then
    VIA_SIGN_IDENTITY="$SIGN_IDENTITY" python3 -I scripts/via-release.py preflight
  fi
  build
  if [ "$CONFIG" = release ]; then
    VIA_SIGN_IDENTITY="$SIGN_IDENTITY" python3 -I scripts/via-release.py signed "$APP"
  fi
  if [ "$MODE" = --stage ]; then
    trap - EXIT
    echo "Verified without installing: $APP"
    exit 0
  fi
  if dev_app_running; then echo "Quit $NAME before replacing it." >&2; exit 1; fi
  # Preserve the stage for recovery on an unexpected installation error.
  trap - EXIT
  python3 -I scripts/via_install.py "$APP"
  rm -rf "$STAGE"
  echo "Built $FINAL_APP"
  exit 0
fi
if [ "$MODE" = --bundle ]; then
  build && echo "Built $APP"
  exit $?
fi
if build; then
  launch
else
  [ "$MODE" = --once ] && exit 1
  echo "✗ Build failed; fix it and save to retry."
fi
if [ "$MODE" = --once ]; then wait "$PID"; exit 0; fi

echo "Watching Sources/, Packages/CraCore/Sources/ and resources/ (Ctrl-C to quit)"
while true; do
  sleep 0.4
  changed || continue
  sleep 0.2  # let editors finish multi-file saves
  echo "↻ Change detected, rebuilding..."
  start=$(date +%s)
  if build; then
    launch
    echo "✓ Relaunched in $(( $(date +%s) - start ))s"
  else
    echo "✗ Rebuild failed; fix the error and save to retry."
  fi
done
