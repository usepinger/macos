#!/usr/bin/env bash
# Builds a release Pinger.app bundle (menu bar only) with Sparkle embedded.
#
# Usage:
#   scripts/build-app.sh [version] [build-number]
#
# Environment:
#   SIGN_IDENTITY   codesign identity (default: "-" for ad-hoc local signing)
#   OUTPUT_DIR      where Pinger.app is written (default: build-output)
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${1:-0.1.0}"
BUILD_NUMBER="${2:-1}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
OUTPUT_DIR="${OUTPUT_DIR:-build-output}"

echo "==> swift build -c release"
swift build -c release --product PingerApp

BIN_DIR="$(swift build -c release --show-bin-path)"
APP="$OUTPUT_DIR/Pinger.app"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/PingerApp" "$APP/Contents/MacOS/Pinger"
cp Resources/Info.plist "$APP/Contents/Info.plist"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"

# Embed Sparkle.framework (SwiftPM puts it next to the built binary).
if [ -d "$BIN_DIR/Sparkle.framework" ]; then
  cp -R "$BIN_DIR/Sparkle.framework" "$APP/Contents/Frameworks/"
else
  echo "error: Sparkle.framework not found in $BIN_DIR" >&2
  exit 1
fi

# Make sure the binary can find the embedded framework.
if ! otool -l "$APP/Contents/MacOS/Pinger" | grep -q "@executable_path/../Frameworks"; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Pinger"
fi

echo "==> Codesigning (identity: $SIGN_IDENTITY)"
SIGN_ARGS=(--force --sign "$SIGN_IDENTITY")
if [ "$SIGN_IDENTITY" != "-" ]; then
  SIGN_ARGS+=(--options runtime --timestamp)
fi
codesign "${SIGN_ARGS[@]}" --deep "$APP/Contents/Frameworks/Sparkle.framework"
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"

echo "==> Built $APP (version $VERSION, build $BUILD_NUMBER)"
