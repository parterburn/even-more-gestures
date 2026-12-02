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

# swift build (Swift Build backend) leaves per-architecture intermediates under
# .build/out/Intermediates.noindex/<Module>.build/<Config>/<Module>-p.build/Objects-normal/<arch>/:
# the compiler's <Module>-primary.swiftconstvalues (from the const-values flags in
# build-app.sh) and the linker's <Module>_dependency_info.dat. The processor reads the
# latter to confirm the executable links AppIntents.framework and otherwise skips
# extraction ("no AppIntents.framework dependency found"). A universal build makes one
# set per architecture; the metadata is the same, so the newest one will do.
LINKER_DEPS="$(find .build -path "*/$MODULE-p.build/Objects-normal/*/${MODULE}_dependency_info.dat" -exec ls -t {} + 2>/dev/null | head -n 1)"
if [ -z "$LINKER_DEPS" ]; then
  echo "error: no ${MODULE}_dependency_info.dat under .build. Was the app built with swift build?" >&2
  exit 1
fi
OBJ_DIR="$(dirname "$LINKER_DEPS")"
ARCH="$(basename "$OBJ_DIR")"
CONST_VALUES="$(find "$OBJ_DIR" -maxdepth 1 -name '*.swiftconstvalues' -print | head -n 1)"
if [ -z "$CONST_VALUES" ]; then
  echo "error: no .swiftconstvalues in $OBJ_DIR. Was swift build run with the const-values flags?" >&2
  exit 1
fi
cp "$LINKER_DEPS" "$WORK/dependency_info.dat"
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
  --target-triple "$ARCH-apple-macos$DEPLOYMENT_TARGET" \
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
