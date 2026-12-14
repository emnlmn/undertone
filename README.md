# Undertone

Dictation for the Mac that never leaves the Mac. Hold **fn**, speak, let go: the text is typed into whatever field is in focus,
in any app. The speech is read on the Neural Engine by NVIDIA's Parakeet TDT 0.6B v3 (25 European languages, Italian and English
included, punctuation and capitals included), through [FluidAudio](https://github.com/FluidInference/FluidAudio). No account, no
server, no audio kept.

- **Hold fn**: dictate while it is held; the text is typed on release.
- **Double-tap fn**: hands-free; press fn again to finish.
- **Esc**, a single tap, or fn used with another key: the dictation is dropped.
- **⌥M or the pill's second button**: the Notetaker. The text is kept as a note, one Markdown file each in
  `~/Library/Application Support/Undertone/Notes`, not typed.
- **The pill**: one capsule at the bottom of the screen that changes shape. The voice is a trace that scrolls and fades; held with fn
  it is only the trace, hands-free ✕ and ✓ come in from the sides; when you finish, a light runs over the trace while the model
  reads it, then "✓ 23 words · 0.2 s" says what went in and how fast the Mac read it. A cancelled dictation offers Undo for 5 s,
  with its time running out under the button. While the model downloads, the idle bar is its progress. Reduce Motion keeps only
  the fades. `Undertone --preview <state>` holds the pill in one state, to look at it.
- **Menu bar**: the model's state, the last dictations (click to copy), Copy Last Dictation, the vocabulary, Launch at Login.
- **History**: every dictation is kept in `~/Library/Application Support/Undertone/history.json`, so nothing is lost when no field
  took the text.
- **Vocabulary**: `~/Library/Application Support/Undertone/vocabulary.txt`, one name or word a line; the model favours them.
  Edited from the menu, applied to the next dictation.

## Build and run

Needs macOS 14+, Apple silicon, Xcode 16+ (Swift 6.2 tools).

```sh
make test      # unit tests of UndertoneCore
make run       # build/Undertone.app, signed, and open it
make install   # into /Applications
make log       # the app's log, live
```

The first launch downloads the model (about 470 MB, into `~/Library/Application Support/FluidAudio`) and compiles it for the
Neural Engine: about 75 s once. Later launches load it in 0.2 s.

`Undertone --transcribe <audio file>` (the binary in `.build/out/Products/Release/` or `build/Undertone.app/Contents/MacOS/`)
loads the model, prints the text of the file and ends: a check of the engine with no microphone and no permission.

### Permissions

- **Microphone**: asked at the first launch.
- **Accessibility**: to hear fn in every app and to type the text (⌘V). System Settings › Privacy & Security › Accessibility.
- **System Settings › Keyboard › "Press 🌐 key to"**: set it to **Do Nothing**, or macOS also opens its emoji picker or its own
  dictation. The menu says so when it is not.

`scripts/bundle.sh` signs with the first "Developer ID Application" or "Apple Development" identity it finds (`SIGN_IDENTITY` to
choose). A stable identity keeps the two grants across rebuilds; with ad-hoc signing macOS asks again after every build.

## Layout

| | |
|---|---|
| `Sources/UndertoneCore` | Pure logic, tested: the fn gesture (`HoldGesture`), vocabulary, history, level meter, inserted text |
| `Sources/Undertone` | The app: `Controller` (the flow), `Engine` (FluidAudio), `Recorder` (AVAudioEngine → 16 kHz), `Inserter` (pasteboard + ⌘V), `Hotkey` (fn), `Overlay` (the pill), `StatusMenu` |
| `Resources` | `Info.plist` (menu bar only, `LSUIElement`), entitlements (microphone under the hardened runtime) |
| `scripts/bundle.sh` | Builds and signs `build/Undertone.app` |

## How the text gets in

The text is put on the pasteboard and ⌘V is posted; what the pasteboard held is put back 0.6 s later, unless something else was
copied meanwhile. The item is marked transient (nspasteboard.org), so clipboard managers skip it. ⌘V is posted as the key code of
V on an ANSI layout: fine on QWERTY and QWERTZ/AZERTY variants, wrong on Dvorak.

## Next

- A space before the text when the cursor follows a word (read the field with the Accessibility API).
- Text cleanup with a local LLM: fillers, lists, "scratch that". Latency to measure first.
- Choose the microphone (Bluetooth headsets drop to call quality when their microphone opens).
- Notarization (Developer ID), DMG, Sparkle updates.
- Settings window: shortcut, model (`.ultra`), language hint.

## Credits

NVIDIA Parakeet TDT 0.6B v3 (CC-BY-4.0); Core ML conversion by FluidInference (CC-BY-4.0); FluidAudio (Apache-2.0).
