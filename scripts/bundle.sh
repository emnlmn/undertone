#!/usr/bin/env bash
# Builds build/Undertone.app from the release binary and signs it.
#
#   SIGN_IDENTITY   the codesign identity; default: a "Developer ID Application" one, as the releases have, or an "Apple Development" one,
#                   else ad-hoc ("-"). A stable identity keeps the Microphone and Accessibility grants across rebuilds;
#                   ad-hoc signing makes macOS ask again after every build.
#   BUNDLE_ID, VERSION, BUILD   what Info.plist says.
#   AUTO_UPDATE     true in a release: the app looks for updates on its own. Default false: a build made here is not replaced by the
#                   latest release behind your back; "Check for Updates…" works in both.
#   CONFIG          release (default), or debug: built in seconds after a change, not optimized; for `make dev` only.
set -euo pipefail
cd "$(dirname "$0")/.."

BUNDLE_ID="${BUNDLE_ID:-dev.undertone.Undertone}"
# The version is the latest tag without its "v" (v0.2.0 -> 0.2.0); the plist default if there is no tag.
TAG_VERSION="$(git describe --tags --abbrev=0 2>/dev/null | sed 's/^v//' || true)"
VERSION="${VERSION:-${TAG_VERSION:-0.1.0}}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

CONFIG="${CONFIG:-release}"
swift build -c "$CONFIG" --arch arm64
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)"

APP=build/Undertone.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Undertone" "$APP/Contents/MacOS/Undertone"
# Sparkle, for the updates. Without its XPC services, which only a sandboxed app needs.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/B/XPCServices"
# The icon, drawn by the app itself from the same geometry as its menu bar mark (Mark.swift).
ICONSET="$(mktemp -d)/Undertone.iconset"
"$BIN/Undertone" --iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/Undertone.icns"
rm -rf "$(dirname "$ICONSET")"
sed -e "s/\$(BUNDLE_ID)/$BUNDLE_ID/" -e "s/\$(VERSION)/$VERSION/" -e "s/\$(BUILD)/$BUILD/" \
  -e "s/\$(AUTO_UPDATE)/${AUTO_UPDATE:-false}/" Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
# The strings (Localizable.xcstrings: en, it, es, fr, de), compiled here into one .lproj folder per language in the app's
# Resources, before signing, so the app finds them in its main bundle. Compiling here, and not leaving it to SwiftPM,
# gives the same result on any Xcode: an older one leaves the catalog uncompiled in its resource bundle.
xcrun xcstringstool compile --output-directory "$APP/Contents/Resources" Sources/Undertone/Resources/Localizable.xcstrings
[[ -d "$APP/Contents/Resources/en.lproj" ]] || { echo "The strings were not compiled" >&2; exit 1; }

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  # Sorted backwards, Developer ID comes first: with the releases' identity, macOS keeps one set of permissions for both.
  SIGN_IDENTITY="$(security find-identity -v -p codesigning | grep -Eo '"(Developer ID Application|Apple Development): [^"]+"' | sort -r | head -1 | tr -d '"' || true)"
  SIGN_IDENTITY="${SIGN_IDENTITY:--}"
fi
# Notarization needs Apple's secure timestamp; a build that is not a release skips it, so it builds offline.
TIMESTAMP=--timestamp=none
[[ "$SIGN_IDENTITY" == "Developer ID Application"* && "${AUTO_UPDATE:-false}" == true ]] && TIMESTAMP=--timestamp
ENTITLEMENTS="$(mktemp)"
trap 'rm -f "$ENTITLEMENTS"' EXIT
cp Resources/Undertone.entitlements "$ENTITLEMENTS"
# Signed ad-hoc, the app and Sparkle have no team in common, and the hardened runtime would refuse to load it.
[[ "$SIGN_IDENTITY" == "-" ]] && plutil -insert 'com\.apple\.security\.cs\.disable-library-validation' -bool true "$ENTITLEMENTS"
# From the inside out, each with our identity: notarization wants it, and --deep is not the way.
for part in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE"; do
  codesign --force --options runtime "$TIMESTAMP" --sign "$SIGN_IDENTITY" "$part"
done
codesign --force --options runtime "$TIMESTAMP" --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"
echo "Built $APP (signed: ${SIGN_IDENTITY%%:*})"
