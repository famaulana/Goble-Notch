#!/usr/bin/env bash
# Build Release and fail if the binary is over budget or links non-system libraries.
#   ARCH=x86_64 scripts/size-report.sh   # check the Intel build (default: arm64)
set -euo pipefail
cd "$(dirname "$0")/.."
BUDGET_KB="${BUDGET_KB:-4096}"
ARCH="${ARCH:-arm64}"
BUILD_DIR="$(pwd)/build/size"

xcodegen generate >/dev/null
xcodebuild -project GobleNotch.xcodeproj -scheme GobleNotch -configuration Release \
  -derivedDataPath "$BUILD_DIR" ARCHS="$ARCH" EXCLUDED_ARCHS="" ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO build | tail -n 3

APP="$BUILD_DIR/Build/Products/Release/Goble Notch.app"
BIN="$APP/Contents/MacOS/Goble Notch"
SIZE_KB=$(( $(stat -f%z "$BIN") / 1024 ))
APP_KB=$(du -sk "$APP" | cut -f1)

echo "Binary:     ${SIZE_KB} KB (budget ${BUDGET_KB} KB)"
echo "App bundle: ${APP_KB} KB"
echo "Archs:      $(lipo -archs "$BIN")"

NONSYS=$(otool -L "$BIN" | tail -n +2 | grep -v -E '/System/Library/|/usr/lib/' || true)
if [[ -n "$NONSYS" ]]; then echo "✗ Non-system libraries:"; echo "$NONSYS"; exit 1; fi
if (( SIZE_KB > BUDGET_KB )); then echo "✗ Over budget"; exit 1; fi
echo "✓ Size OK"
