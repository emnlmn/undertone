#!/usr/bin/env bash
# Builds build/Undertone.app from the release binary and signs it.
#
#   SIGN_IDENTITY   the codesign identity; default: the first "Apple Development" or "Developer ID Application" one found,
#                   else ad-hoc ("-"). A stable identity keeps the Microphone and Accessibility grants across rebuilds;
#                   ad-hoc signing makes macOS ask again after every build.
#   BUNDLE_ID, VERSION, BUILD   what Info.plist says.
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="${BUNDLE_ID:-dev.undertone.Undertone}"
# The version is the latest tag without its "v" (v0.2.0 -> 0.2.0); the plist default if there is no tag.
TAG_VERSION="$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)"
VERSION="${VERSION:-${TAG_VERSION:-0.1.0}}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)"

APP=build/Undertone.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Undertone" "$APP/Contents/MacOS/Undertone"
# The icon, drawn by the app itself from the same geometry as its menu bar mark (Mark.swift).
ICONSET="$(mktemp -d)/Undertone.iconset"
"$BIN/Undertone" --iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Undertone.icns"
rm -rf "$(dirname "$ICONSET")"
sed -e "s/\$(BUNDLE_ID)/$BUNDLE_ID/" -e "s/\$(VERSION)/$VERSION/" -e "s/\$(BUILD)/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# The compiled strings (Localizable.xcstrings: en, it, es, fr, de): the en.lproj folders SwiftPM puts in its resource bundle, copied
# into the app's Resources, before signing, so the app finds them in its main bundle.
LPROJ_COUNT=0
while IFS= read -r -d '' LPROJ; do
  cp -R "$LPROJ" "$APP/Contents/Resources/"
  LPROJ_COUNT=$((LPROJ_COUNT + 1))
done < <(find "$BIN/Undertone_Undertone.bundle" -name '*.lproj' -type d -print0)
[[ "$LPROJ_COUNT" -gt 0 ]] || { echo "No .lproj folders in $BIN/Undertone_Undertone.bundle" >&2; exit 1; }

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep -Eo '"(Developer ID Application|Apple Development): [^"]+"' | head -1 | tr -d '"' || true)"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
# Notarization needs Apple's secure timestamp; a local or ad-hoc build skips it, so it builds offline.
TIMESTAMP=--timestamp=none
[[ "$SIGN_IDENTITY" == "Developer ID Application"* ]] && TIMESTAMP=--timestamp
codesign --force --options runtime "$TIMESTAMP" --entitlements Resources/Undertone.entitlements --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (signed: ${SIGN_IDENTITY%%:*})"
