#!/usr/bin/env bash
# Build the DMG and publish it as a GitHub Release for the current version.
#   scripts/publish-release.sh            # ad-hoc signed build
#   TEAM_ID=… NOTARY_PROFILE=goble scripts/publish-release.sh   # signed + notarized
set -euo pipefail
cd "$(dirname "$0")/.."

command -v gh >/dev/null || brew install gh
gh auth status >/dev/null 2>&1 || gh auth login

VERSION=$(awk -F'"' '/MARKETING_VERSION/{print $2; exit}' project.yml)
TAG="v$VERSION"
NOTES="docs/release-notes/$TAG.md"
[[ -f "$NOTES" ]] || { echo "✗ Missing $NOTES"; exit 1; }

git push -u origin main
git push -f origin "$TAG"          # tag may have been re-created locally

scripts/release.sh
DMG="dist/GobleNotch-$VERSION.dmg"

if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "$DMG" "$DMG.sha256" --clobber
  gh release edit "$TAG" --notes-file "$NOTES"
else
  gh release create "$TAG" "$DMG" "$DMG.sha256" \
    --title "Goble Notch $VERSION" --notes-file "$NOTES" --latest
fi
echo "✓ https://github.com/famaulana/Goble-Notch/releases/tag/$TAG"
