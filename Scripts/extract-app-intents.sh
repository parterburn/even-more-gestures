#!/bin/bash
# Writes Metadata.appintents into a SwiftPM-built app, the step Xcode normally runs as
# "Extract App Intents Metadata". Without it macOS never sees the App Shortcuts in
# Sources/EvenMoreGestures/App/AppShortcuts.swift, so they don't show up in Spotlight.
#
# Usage: Scripts/extract-app-intents.sh <path to .app> <swift build bin dir>
# Run it after the binary is copied in and before codesign, so the signature covers it.
# The processor's flags are not public API and can change between Xcode releases.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$1"; BIN_DIR="$2"
MODULE=EvenMoreGestures
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Contents/Info.plist")"
DEPLOYMENT_TARGET="$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
PROCESSOR="$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)"
if [ -z "$PROCESSOR" ]; then
  echo "error: appintentsmetadataprocessor not found. It ships with Xcode, not the Command Line Tools." >&2
  exit 1
fi
TOOLCHAIN_DIR="$(cd "$(dirname "$PROCESSOR")/../.." && pwd)"
SDK_ROOT="$(xcrun --sdk macosx --show-sdk-path)"
XCODE_BUILD="$(xcodebuild -version | awk '/Build version/ { print $3 }')"
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT

# The compiler writes <Module>.swiftconstvalues when built with EMIT_CONST_VALUES flags
# (see build-app.sh). A universal build makes one per architecture; any one will do.
CONST_VALUES="$(find .build -name "$MODULE.swiftconstvalues" -newer Package.swift -print 2>/dev/null | head -n 1)"
if [ -z "$CONST_VALUES" ]; then
  CONST_VALUES="$(find .build -name '*.swiftconstvalues' -path "*$MODULE*" -print 2>/dev/null | head -n 1)"
fi
if [ -z "$CONST_VALUES" ]; then
  echo "error: no $MODULE.swiftconstvalues under .build. Was swift build run with the const-values flags?" >&2
  exit 1
fi
echo "$CONST_VALUES" > "$WORK/constvalues.list"
find "$PWD/Sources/$MODULE" -name '*.swift' > "$WORK/sources.list"
: > "$WORK/metadata.list"; : > "$WORK/static-metadata.list"

"$PROCESSOR" \
  --toolchain-dir "$TOOLCHAIN_DIR" \
  --module-name "$MODULE" \
  --sdk-root "$SDK_ROOT" \
  --xcode-version "$XCODE_BUILD" \
  --platform-family macOS \
  --deployment-target "$DEPLOYMENT_TARGET" \
  --bundle-identifier "$BUNDLE_ID" \
  --output "$APP/Contents/Resources" \
  --target-triple "$(uname -m)-apple-macos$DEPLOYMENT_TARGET" \
  --binary-file "$APP/Contents/MacOS/$MODULE" \
  --dependency-file "$WORK/dependency_info.dat" \
  --stringsdata-file "$WORK/ExtractedAppShortcutsMetadata.stringsdata" \
  --source-file-list "$WORK/sources.list" \
  --metadata-file-list "$WORK/metadata.list" \
  --static-metadata-file-list "$WORK/static-metadata.list" \
  --swift-const-vals-list "$WORK/constvalues.list" \
  --compile-time-extraction \
  --deployment-aware-processing \
  --no-app-shortcuts-localization

ACTIONS="$APP/Contents/Resources/Metadata.appintents/extract.actionsdata"
if [ ! -s "$ACTIONS" ] || ! grep -q OpenGestureSettingsIntent "$ACTIONS"; then
  echo "error: $ACTIONS is missing or does not list OpenGestureSettingsIntent" >&2
  exit 1
fi
echo "App Intents metadata: $APP/Contents/Resources/Metadata.appintents"
