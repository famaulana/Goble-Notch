#!/usr/bin/env bash
# Generate GobleNotch.xcodeproj from project.yml and open it.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "→ Installing XcodeGen via Homebrew"
  brew install xcodegen
fi

xcodegen generate
echo "→ Open GobleNotch.xcodeproj, set your signing team on the GobleNotch target, then Run (⌘R)."
open GobleNotch.xcodeproj
