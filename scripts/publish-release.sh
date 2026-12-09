#!/usr/bin/env bash
# Build both DMGs (Apple Silicon + Intel) and publish them as a GitHub Release for the current version.
#   TEAM_ID=… NOTARY_PROFILE=goble scripts/publish-release.sh   # signed + notarized
#
# Runs only from a clean `main` that contains the commit tagged v<version> (create the tag first:
# git tag v1.1.0 && …). Never force-pushes the tag: if it already exists on GitHub at another
# commit, it stops unless FORCE_TAG=1.
set -euo pipefail
cd "$(dirname "$0")/.."

command -v gh >/dev/null || brew install gh
gh auth status >/dev/null 2>&1 || gh auth login

VERSION=$(awk -F'"' '/MARKETING_VERSION/{print $2; exit}' project.yml)
TAG="v$VERSION"
NOTES="docs/release-notes/$TAG.md"
[[ -f "$NOTES" ]] || { echo "✗ Missing $NOTES"; exit 1; }

BRANCH=$(git rev-parse --abbrev-ref HEAD)
[[ "$BRANCH" == "main" ]] || { echo "✗ Publish from main (current branch: $BRANCH)."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "✗ Working tree isn't clean. Commit or stash first:"; git status --short; exit 1; }
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || { echo "✗ Tag $TAG doesn't exist. Tag the release commit on main first: git tag $TAG"; exit 1; }
TAG_COMMIT=$(git rev-parse "$TAG^{commit}")
git merge-base --is-ancestor "$TAG_COMMIT" main || { echo "✗ main doesn't contain $TAG ($TAG_COMMIT)."; exit 1; }

# Ask origin directly (a plain fetch would refuse to clobber a moved tag and abort here).
REMOTE_TAG=$(git ls-remote origin "refs/tags/$TAG^{}" | awk '{print $1}')
[[ -n "$REMOTE_TAG" ]] || REMOTE_TAG=$(git ls-remote origin "refs/tags/$TAG" | awk '{print $1}')

# Build and check every asset before anything is pushed.
rm -f dist/GobleNotch-"$VERSION"*.dmg dist/GobleNotch-"$VERSION"*.sha256
scripts/release.sh
DMG="dist/GobleNotch-$VERSION.dmg"              # Apple Silicon (arm64)
DMG_INTEL="dist/GobleNotch-$VERSION-Intel.dmg"  # Intel (x86_64)
ASSETS=("$DMG" "$DMG.sha256" "$DMG_INTEL" "$DMG_INTEL.sha256")
for f in "${ASSETS[@]}"; do
  [[ -f "$f" ]] || { echo "✗ Missing $f. scripts/release.sh must build both the Apple Silicon and the Intel DMG."; exit 1; }
done
# Unversioned copies so the website can link to releases/latest/download/<name> without a bump each release.
cp "$DMG" dist/GobleNotch-AppleSilicon.dmg
cp "$DMG_INTEL" dist/GobleNotch-Intel.dmg
ASSETS+=(dist/GobleNotch-AppleSilicon.dmg dist/GobleNotch-Intel.dmg)

git push -u origin main
if [[ -z "$REMOTE_TAG" ]]; then
  git push origin "$TAG"
elif [[ "$REMOTE_TAG" == "$TAG_COMMIT" ]]; then
  echo "Tag $TAG is already on origin at $TAG_COMMIT."
elif [[ "${FORCE_TAG:-}" == "1" ]]; then
  echo "⚠︎  FORCE_TAG=1 → moving $TAG on origin from $REMOTE_TAG to $TAG_COMMIT."
  git push -f origin "$TAG"
else
  echo "✗ Tag $TAG already exists on origin at $REMOTE_TAG (local: $TAG_COMMIT). Set FORCE_TAG=1 to move it."
  exit 1
fi

if gh release view "$TAG" >/dev/null 2>&1; then
  gh release upload "$TAG" "${ASSETS[@]}" --clobber
  gh release edit "$TAG" --notes-file "$NOTES"
else
  gh release create "$TAG" "${ASSETS[@]}" \
    --title "Goble Notch $VERSION" --notes-file "$NOTES" --latest
fi
echo "✓ https://github.com/famaulana/Goble-Notch/releases/tag/$TAG"
