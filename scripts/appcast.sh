#!/usr/bin/env bash
# Writes build/appcast.xml, the feed the app reads to update itself: the version in build/Undertone.dmg, its notes from CHANGELOG.md,
# and the signatures of both the feed and the disk image.
#
#   TAG                  the release it belongs to, v0.7.0: where the disk image is downloaded from.
#   SPARKLE_PRIVATE_KEY  the private half of SUPublicEDKey (Info.plist); default: the one in this Mac's keychain, account "undertone".
#   DOWNLOADS            where the disk image is; default: the GitHub release of TAG.
set -euo pipefail
cd "$(dirname "$0")/.."

: "${TAG:?TAG is missing, as v0.7.0}"
DOWNLOADS="${DOWNLOADS:-https://github.com/emnlmn/undertone/releases/download/$TAG/}"
TOOLS=.build/artifacts/sparkle/Sparkle/bin
FEED=build/appcast.xml
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp build/Undertone.dmg "$STAGE/"
awk -v v="${TAG#v}" '/^## / { on = ($2 == v); next } on' CHANGELOG.md > "$STAGE/Undertone.md"
[[ -n "$(tr -d '[:space:]' < "$STAGE/Undertone.md")" ]] || { echo "CHANGELOG.md has no section for ${TAG#v}" >&2; exit 1; }

# The key goes in by standard input, never on a command line.
with_key() {
  if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then printf '%s' "$SPARKLE_PRIVATE_KEY" | "$@" --ed-key-file -; else "$@" --account undertone; fi
}
rm -f "$FEED"
# No deltas: the whole app is a few megabytes.
with_key "$TOOLS/generate_appcast" --embed-release-notes --maximum-deltas 0 --download-url-prefix "$DOWNLOADS" \
  --link https://emnlmn.github.io/undertone/ -o "$FEED" "$STAGE"

# A feed signed with another key would leave every installed app unable to update: checked here, before anything is published.
SIGNATURE="$(sed -n 's/.*sparkle:edSignature="\([^"]*\)".*/\1/p' "$FEED" | head -1)"
[[ -n "$SIGNATURE" ]] || { echo "The disk image was not signed: is the key the one of SUPublicEDKey?" >&2; exit 1; }
with_key "$TOOLS/sign_update" --verify build/Undertone.dmg "$SIGNATURE"
with_key "$TOOLS/sign_update" --verify "$FEED"
echo "Built $FEED"
