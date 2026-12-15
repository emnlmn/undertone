#!/usr/bin/env bash
# Packs build/Undertone.app into build/Undertone.dmg: the app and a link to /Applications, to drag one onto the other.
#   SIGN_IDENTITY   signs the disk image too when it is a "Developer ID Application" identity (notarization wants both).
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Undertone.app
DMG=build/Undertone.dmg
[[ -d "$APP" ]] || { echo "No $APP: run scripts/bundle.sh first" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Undertone.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
# hdiutil now and then finds the volume busy on a fresh runner; a second try is enough.
for attempt in 1 2 3; do
  hdiutil create -volname Undertone -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null && break
  [[ $attempt == 3 ]] && exit 1
  sleep 5
done

if [[ "${SIGN_IDENTITY:-}" == "Developer ID Application"* ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
echo "Built $DMG"
