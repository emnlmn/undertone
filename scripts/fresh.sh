#!/usr/bin/env bash
# Tries the welcome as on a new Mac: Undertone's settings are put aside and its Microphone and Accessibility permissions taken back,
# so macOS asks again. Notes, dictations, vocabulary, known voices and models are not touched. `fresh.sh back` puts the settings
# back; the permissions are given again in the welcome.
set -euo pipefail

ID=dev.undertone.Undertone
APP=/Applications/Undertone.app
KEPT="$HOME/Library/Application Support/Undertone/settings-aside.plist"
running() { pgrep -f "^$APP/Contents/MacOS/Undertone" || true; }

case "${1:-}" in
  "") ;;
  back) [[ -e "$KEPT" ]] || { echo "No settings aside." >&2; exit 1; } ;;
  *) echo "usage: fresh.sh [back]" >&2; exit 2 ;;
esac

PID="$(running | head -1)"
if [[ -n "$PID" ]]; then
  if pmset -g assertions | grep -q "Created for PID: $PID\\."; then echo "Undertone is recording: try again when it has ended." >&2; exit 1; fi
  osascript -e 'quit app "Undertone"' || true
  for ((i = 0; i < 50; i++)); do [[ -z "$(running)" ]] && break; sleep 0.1; done
  [[ -z "$(running)" ]] || { echo "Undertone did not quit: nothing changed." >&2; exit 1; }
fi

if [[ "${1:-}" == back ]]; then
  defaults delete "$ID" 2>/dev/null || true
  defaults import "$ID" "$KEPT"
  rm "$KEPT"
  echo "Settings are back."
else
  # A second time in a row, what is aside is the owner's own: it is not written over with a trial's.
  if [[ ! -e "$KEPT" ]]; then
    defaults export "$ID" "$KEPT"
    plutil -lint -s "$KEPT"
  fi
  defaults delete "$ID" 2>/dev/null || true
  tccutil reset Microphone "$ID"
  tccutil reset Accessibility "$ID"
  echo "As new. When you are done: make fresh-back"
fi
for _ in 1 2 3 4 5; do open "$APP" 2>/dev/null && break; sleep 0.4; done
