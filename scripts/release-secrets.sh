#!/usr/bin/env bash
# Gives GitHub what a release is signed with (RELEASING.md says how to get each). Once, and again when a certificate is renewed.
#   scripts/release-secrets.sh <DeveloperID.p12> <AuthKey_XXXXXXXXXX.p8> <issuer id>
# Asks for the .p12's password. The Sparkle key comes from this Mac's keychain, account "undertone".
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 3 ]] || { sed -n '3p' "$0" | sed 's/^# */usage:/' >&2; exit 2; }
P12="$1" P8="$2" ISSUER="$3"
KEY_ID="$(basename "$P8" .p8)"; KEY_ID="${KEY_ID#AuthKey_}"
KEYS=.build/artifacts/sparkle/Sparkle/bin/generate_keys
[[ -x "$KEYS" ]] || swift package resolve

read -rsp "Password of $(basename "$P12"): " PASSWORD; echo
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
# Everything is checked before the first secret is sent.
openssl pkcs12 -in "$P12" -passin stdin -nokeys -legacy <<< "$PASSWORD" 2>/dev/null | grep "Developer ID Application" >/dev/null ||
  openssl pkcs12 -in "$P12" -passin stdin -nokeys <<< "$PASSWORD" 2>/dev/null | grep "Developer ID Application" >/dev/null ||
  { echo "Wrong password, or not a Developer ID Application certificate." >&2; exit 1; }
xcrun notarytool history --key "$P8" --key-id "$KEY_ID" --issuer "$ISSUER" >/dev/null
# Info.plist is a template until bundle.sh fills it in, and plutil refuses it: the key is read as text.
PUBLIC="$(sed -n '/SUPublicEDKey/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}' Resources/Info.plist)"
[[ -n "$PUBLIC" && "$("$KEYS" --account undertone -p)" == "$PUBLIC" ]] ||
  { echo "The Sparkle key in the keychain is not the one of Info.plist." >&2; exit 1; }
"$KEYS" --account undertone -x "$STAGE/sparkle" >/dev/null

base64 -i "$P12" | gh secret set DEVELOPER_ID_P12
printf '%s' "$PASSWORD" | gh secret set DEVELOPER_ID_P12_PASSWORD
gh secret set NOTARY_KEY < "$P8"
printf '%s' "$KEY_ID" | gh secret set NOTARY_KEY_ID
printf '%s' "$ISSUER" | gh secret set NOTARY_ISSUER_ID
tr -d '\n' < "$STAGE/sparkle" | gh secret set SPARKLE_PRIVATE_KEY
echo "Done: a tag v* now makes a signed, notarized release that installed apps update to."
