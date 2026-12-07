#!/usr/bin/env bash
# Production build of Goble Notch → dist/GobleNotch-<version>.dmg
#
#   Signed + notarized (for sharing):
#     TEAM_ID=ABCDE12345 NOTARY_PROFILE=goble scripts/release.sh
#   One-time notary setup (app-specific password from appleid.apple.com):
#     xcrun notarytool store-credentials goble --apple-id you@example.com --team-id ABCDE12345
#
#   Needs a "Developer ID Application" certificate for that team in your login keychain
#   (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application).
#
#   Unsigned / ad-hoc (your own Macs only; others must right-click → Open):
#     ALLOW_ADHOC=1 scripts/release.sh
set -euo pipefail
cd "$(dirname "$0")/.."

TEAM_ID="${TEAM_ID:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"

# A build for users must be signed and notarized. Ad-hoc only when asked for on purpose.
if [[ -z "$TEAM_ID" || -z "$NOTARY_PROFILE" ]]; then
  if [[ "${ALLOW_ADHOC:-}" != "1" ]]; then
    cat >&2 <<'MSG'
✗ TEAM_ID and NOTARY_PROFILE must both be set for a release build.
  1. Install a "Developer ID Application" certificate (Xcode → Settings → Accounts →
     Manage Certificates → + → Developer ID Application). Your team ID is in parentheses in:
       security find-identity -v -p codesigning | grep "Developer ID Application"
  2. Store notary credentials once (app-specific password from appleid.apple.com):
       xcrun notarytool store-credentials goble --apple-id you@example.com --team-id ABCDE12345
  3. TEAM_ID=ABCDE12345 NOTARY_PROFILE=goble scripts/release.sh
  For a private ad-hoc build that only runs on your own Macs: ALLOW_ADHOC=1 scripts/release.sh
MSG
    exit 1
  fi
  echo "⚠︎  ALLOW_ADHOC=1 → ad-hoc signed build, not notarized. Don't share it."
  TEAM_ID=""; NOTARY_PROFILE=""
fi

# The exact Developer ID identity for TEAM_ID (a generic name is ambiguous with several certs).
SIGN_ID=""; SIGN_NAME=""
if [[ -n "$TEAM_ID" ]]; then
  line=$(security find-identity -v -p codesigning | grep -F "Developer ID Application:" | grep -F "($TEAM_ID)\"" | head -n 1 || true)
  if [[ -z "$line" ]]; then
    echo "✗ No valid \"Developer ID Application: … ($TEAM_ID)\" identity in your keychain." >&2
    echo "  Check: security find-identity -v -p codesigning" >&2
    exit 1
  fi
  SIGN_ID=$(awk '{print $2}' <<<"$line")                       # SHA-1, never ambiguous
  SIGN_NAME=$(sed -n 's/.*"\(.*\)".*/\1/p' <<<"$line")
  echo "Signing as: $SIGN_NAME"
fi

BUILD="$(pwd)/build/release"
DIST="$(pwd)/dist"
rm -rf "$BUILD"; mkdir -p "$BUILD" "$DIST"

step() { printf "\n▸ %s\n" "$*"; }

step "Checking Goble Pro licensing"
if [[ "${GOBLE_SKIP_PRO_PREFLIGHT:-}" == "1" ]]; then
  echo "⚠︎  GOBLE_SKIP_PRO_PREFLIGHT=1 → licence check skipped. Licences won't activate in this build."
else
  scripts/pro/preflight.sh
fi

step "Generating project"
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate >/dev/null

step "Running tests"
xcodebuild -project GobleNotch.xcodeproj -scheme GobleNotch -destination 'platform=macOS' \
  -derivedDataPath "$BUILD/test" test 2>&1 | grep -E "error:|Executed|TEST (SUCCEEDED|FAILED)" | tail -n 5

if [[ -n "$TEAM_ID" ]]; then
  SIGN=(DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$SIGN_NAME")
else
  SIGN=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="-" DEVELOPMENT_TEAM="")
fi

step "Archiving Release"
xcodebuild -project GobleNotch.xcodeproj -scheme GobleNotch -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$BUILD/GobleNotch.xcarchive" \
  "${SIGN[@]}" archive 2>&1 | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" | tail -n 5

APP="$BUILD/GobleNotch.xcarchive/Products/Applications/Goble Notch.app"
[[ -d "$APP" ]] || { echo "✗ Archive failed"; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILDNUM=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")

step "Checking budgets"
BIN="$APP/Contents/MacOS/Goble Notch"
echo "Binary $(( $(stat -f%z "$BIN") / 1024 )) KB · bundle $(du -sk "$APP" | cut -f1) KB · $(lipo -archs "$BIN")"
if otool -L "$BIN" | tail -n +2 | grep -v -E '/System/Library/|/usr/lib/' ; then echo "✗ Non-system library linked"; exit 1; fi

step "Verifying signature"
codesign --verify --deep --strict --verbose=1 "$APP"
codesign -d --entitlements - "$APP" 2>/dev/null | grep -q "camera" || echo "⚠︎  Entitlements missing?"

notarize() {   # $1 = file to submit
  [[ -n "$TEAM_ID" && -n "$NOTARY_PROFILE" ]] || return 0
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

if [[ -n "$TEAM_ID" && -n "$NOTARY_PROFILE" ]]; then
  step "Notarizing app"
  ditto -c -k --keepParent "$APP" "$BUILD/GobleNotch.zip"
  notarize "$BUILD/GobleNotch.zip"
  xcrun stapler staple "$APP"
fi

step "Building DMG"
DMG="$DIST/GobleNotch-$VERSION.dmg"
STAGE="$BUILD/dmg"; rm -rf "$STAGE"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Goble Notch $VERSION" -srcfolder "$STAGE" -ov -format ULFO "$DMG" >/dev/null
if [[ -n "$TEAM_ID" ]]; then codesign --sign "$SIGN_ID" --timestamp "$DMG"; fi
if [[ -n "$TEAM_ID" && -n "$NOTARY_PROFILE" ]]; then
  step "Notarizing DMG"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature -v "$DMG"
fi

# Keep the dSYM for crash symbolication.
ditto -c -k --keepParent "$BUILD/GobleNotch.xcarchive/dSYMs" "$DIST/GobleNotch-$VERSION-dSYMs.zip" 2>/dev/null || true
shasum -a 256 "$DMG" | tee "$DMG.sha256"
printf "\n✓ Goble Notch %s (%s) → %s\n" "$VERSION" "$BUILDNUM" "$DMG"
