#!/usr/bin/env bash
# Release preflight for Goble Pro: refuses to ship a build that can't verify licences.
# Run by scripts/release.sh before archiving. Debug builds and tests don't use it.
#
#   scripts/pro/preflight.sh            # exit 1 with a message if something is still a placeholder
#   GOBLE_SKIP_PRO_PREFLIGHT=1 scripts/release.sh   # local ad-hoc build on purpose (never for users)
set -euo pipefail
cd "$(dirname "$0")/../.."

STORE="GobleNotch/Core/Pro/ProStore.swift"
fail=0
err() { echo "✗ Pro preflight: $*" >&2; fail=1; }

key=$(sed -n 's/.*static let publicKeyBase64 = "\([^"]*\)".*/\1/p' "$STORE")
if [[ -z "$key" || "$key" == REPLACE_* ]]; then
  err "ProStore.publicKeyBase64 is still the placeholder. Run: node scripts/pro/make-license-keys.mjs (docs/LICENSING.md, step 1)."
elif [[ "$(printf '%s' "$key" | base64 -d 2>/dev/null | wc -c | tr -d ' ')" != "32" ]]; then
  err "ProStore.publicKeyBase64 isn't a base64 32-byte Ed25519 public key."
fi

server=$(sed -n 's/.*static let licenseServer = URL(string: "\([^"]*\)").*/\1/p' "$STORE")
[[ "$server" == https://* ]] || err "ProStore.licenseServer must be an https URL (found: ${server:-nothing})."

if [[ $fail -ne 0 ]]; then
  echo "  Fix the above, or set GOBLE_SKIP_PRO_PREFLIGHT=1 for a private ad-hoc build." >&2
  exit 1
fi
echo "✓ Pro preflight: public key and licence server set ($server)"
