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

# ProStore.licenseServers: one URL(string: "…")! per line inside the array literal.
servers=$(awk '/static let licenseServers: \[URL\] = \[/{on=1; next} on && /^[[:space:]]*\]/{exit} on' "$STORE" \
  | sed -n 's/.*URL(string: "\([^"]*\)").*/\1/p')
if [[ -z "$servers" ]]; then
  err "ProStore.licenseServers is empty or couldn't be read (expected URL(string: \"https://…\")! entries)."
fi
for server in $servers; do
  [[ "$server" =~ ^https://[A-Za-z0-9.-]+(/.*)?$ ]] || err "ProStore.licenseServers entry must be an https URL (found: $server)."
done
dupes=$(printf '%s\n' $servers | sort | uniq -d)
[[ -z "$dupes" ]] || err "ProStore.licenseServers lists the same server twice: $dupes"

if [[ $fail -ne 0 ]]; then
  echo "  Fix the above, or set GOBLE_SKIP_PRO_PREFLIGHT=1 for a private ad-hoc build." >&2
  exit 1
fi
echo "✓ Pro preflight: public key and licence servers set ($(echo $servers | tr ' ' ',' | sed 's/,/, /g'))"
