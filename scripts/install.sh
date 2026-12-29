#!/usr/bin/env bash
# Puts build/Undertone.app in /Applications and opens it. Waits for a dictation or a note in progress to end (up to a minute,
# then gives up without touching anything), and for the running app to have quit before it is replaced and opened again.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=/Applications/Undertone.app
# The app alone, begun with no arguments: the agents' `--mcp` processes are the same binary, and stay.
running() { pgrep -f "^$APP/Contents/MacOS/Undertone\$" || true; }

PID="$(running | head -1)"
if [[ -n "$PID" ]]; then
  # Core Audio keeps the Mac awake on behalf of a process that is recording, and names it.
  for ((i = 0; ; i++)); do
    pmset -g assertions | grep -q "Created for PID: $PID\." || break
    [[ $i -eq 0 ]] && echo "Undertone is recording: waiting for it to end…"
    [[ $i -ge 60 ]] && { echo "Still recording: not installed." >&2; exit 1; }
    sleep 1
  done
  osascript -e 'quit app "Undertone"' || true
  for ((i = 0; i < 50; i++)); do [[ -z "$(running)" ]] && break; sleep 0.1; done
  [[ -z "$(running)" ]] || { echo "Undertone did not quit: not installed." >&2; exit 1; }
fi

rm -rf "$APP"
cp -R build/Undertone.app "$APP"
# Launch Services can still be letting go of the app that quit (error -600).
for _ in 1 2 3 4 5; do open "$APP" 2>/dev/null && break; sleep 0.4; done
for ((i = 0; i < 30; i++)); do [[ -n "$(running)" ]] && { echo "Installed and open."; exit 0; }; sleep 0.1; done
echo "Installed, but it did not open." >&2
exit 1
