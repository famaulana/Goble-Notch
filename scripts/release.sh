#!/usr/bin/env bash
# Production build of Goble Notch → two DMGs, one per architecture:
#   dist/GobleNotch-<version>.dmg        Apple Silicon (arm64 only)
#   dist/GobleNotch-<version>-Intel.dmg  Intel (x86_64 only)
# Each gets its own -dSYMs.zip and .sha256. Tests run once.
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

# Pro is disabled (ProStore.everythingFree = true): everything is free and the licence server is
# shut down, so there's nothing to preflight. Turning Pro back on? Restore the
# scripts/pro/preflight.sh step here (honouring GOBLE_SKIP_PRO_PREFLIGHT=1).
step "Checking Goble Pro licensing"
echo "Licensing is disabled (ProStore.everythingFree): everything is free, Pro preflight skipped."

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

notarize() {   # $1 = file to submit
  [[ -n "$TEAM_ID" && -n "$NOTARY_PROFILE" ]] || return 0
  xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait
}

DMGS=()

# Archive → budget/arch check → verify signature → notarize app → DMG → notarize DMG → dSYMs → sha256.
# $1 = arch (arm64 | x86_64), $2 = filename suffix ("" | "-Intel"). Every path is per-arch so
# the passes never clobber each other.
build_variant() {
  local arch="$1" suffix="$2"
  local label=""; [[ "$arch" == "x86_64" ]] && label=" (Intel)"
  local work="$BUILD/$arch"
  local archive="$work/GobleNotch.xcarchive"
  mkdir -p "$work"

  step "Archiving Release ($arch)"
  # Command-line settings beat project.yml (ARCHS: arm64, EXCLUDED_ARCHS: x86_64).
  xcodebuild -project GobleNotch.xcodeproj -scheme GobleNotch -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$archive" -derivedDataPath "$work/dd" \
    ARCHS="$arch" EXCLUDED_ARCHS="" ONLY_ACTIVE_ARCH=NO \
    "${SIGN[@]}" archive 2>&1 | grep -E "error:|ARCHIVE (SUCCEEDED|FAILED)" | tail -n 5

  local app="$archive/Products/Applications/Goble Notch.app"
  [[ -d "$app" ]] || { echo "✗ Archive failed ($arch)"; exit 1; }
  local version buildnum
  version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$app/Contents/Info.plist")
  buildnum=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$app/Contents/Info.plist")
  if [[ -n "${VERSION:-}" && "$VERSION" != "$version" ]]; then
    echo "✗ Version mismatch between passes: $VERSION vs $version"; exit 1
  fi
  VERSION="$version"; BUILDNUM="$buildnum"

  step "Checking budgets ($arch)"
  local bin="$app/Contents/MacOS/Goble Notch" archs
  archs=$(lipo -archs "$bin")
  echo "Binary $(( $(stat -f%z "$bin") / 1024 )) KB · bundle $(du -sk "$app" | cut -f1) KB · $archs"
  [[ "$archs" == "$arch" ]] || { echo "✗ Expected only $arch, got: $archs"; exit 1; }
  if otool -L "$bin" | tail -n +2 | grep -v -E '/System/Library/|/usr/lib/' ; then echo "✗ Non-system library linked"; exit 1; fi

  step "Verifying signature ($arch)"
  codesign --verify --deep --strict --verbose=1 "$app"
  codesign -d --entitlements - "$app" 2>/dev/null | grep -q "camera" || echo "⚠︎  Entitlements missing?"

  if [[ -n "$TEAM_ID" && -n "$NOTARY_PROFILE" ]]; then
    step "Notarizing app ($arch)"
    ditto -c -k --keepParent "$app" "$work/GobleNotch.zip"
    notarize "$work/GobleNotch.zip"
    xcrun stapler staple "$app"
  fi

  step "Building DMG ($arch)"
  local dmg="$DIST/GobleNotch-$version$suffix.dmg"
  local stage="$work/dmg"; rm -rf "$stage"; mkdir -p "$stage"
  cp -R "$app" "$stage/"
  ln -s /Applications "$stage/Applications"
  rm -f "$dmg"
  hdiutil create -volname "Goble Notch $version$label" -srcfolder "$stage" -ov -format ULFO "$dmg" >/dev/null
  if [[ -n "$TEAM_ID" ]]; then codesign --sign "$SIGN_ID" --timestamp "$dmg"; fi
  if [[ -n "$TEAM_ID" && -n "$NOTARY_PROFILE" ]]; then
    step "Notarizing DMG ($arch)"
    notarize "$dmg"
    xcrun stapler staple "$dmg"
    spctl --assess --type open --context context:primary-signature -v "$dmg"
  fi

  # Keep the dSYM for crash symbolication.
  ditto -c -k --keepParent "$archive/dSYMs" "$DIST/GobleNotch-$version$suffix-dSYMs.zip" 2>/dev/null || true
  (cd "$(dirname "$dmg")" && shasum -a 256 "$(basename "$dmg")") | tee "$dmg.sha256"   # bare filename: works with shasum -c anywhere
  DMGS+=("$dmg")
}

VERSION=""; BUILDNUM=""
build_variant arm64 ""
build_variant x86_64 "-Intel"

printf "\n✓ Goble Notch %s (%s)\n" "$VERSION" "$BUILDNUM"
for d in "${DMGS[@]}"; do printf "  → %s\n" "$d"; done
