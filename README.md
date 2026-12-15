<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="Undertone's icon: a black island with three voice bars cut out of it">
</p>

<h1 align="center">Undertone</h1>

<p align="center">
  <strong>Hold fn and speak.</strong><br>
  Dictation for the Mac in 25 languages, read on the Neural Engine. Your voice never leaves the Mac.
</p>

<p align="center">
  <a href="https://github.com/emnlmn/undertone/actions/workflows/ci.yml"><img src="https://github.com/emnlmn/undertone/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-only-000000" alt="Apple silicon only">
  <img src="https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white" alt="Swift 6.2">
  <img src="https://img.shields.io/badge/runs-on%20device-2ea44f" alt="Runs on device">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/emnlmn/undertone?color=blue" alt="License"></a>
</p>

<p align="center">
  <img src=".github/assets/island.png" width="824" alt="The island at the top of the screen: listening, reading, 23 words typed in 0.2 seconds, and a note being taken">
</p>

Undertone lives in the menu bar and in a small black island at the top of the screen. Hold **fn**, say what you would have
typed, let go: the words land in whatever field has the cursor, in any app. Mail, Slack, a document, a prompt to a coding agent.

The speech is read by NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) on the Neural Engine,
through [FluidAudio](https://github.com/FluidInference/FluidAudio). No account, no server, no audio kept.

## Why Undertone

- **Private by construction.** The model runs on your Mac. What you say is never sent anywhere.
- **Faster than typing.** On an M1 Max, 6.5 s of speech is read in 0.15 s. The island tells you each time: ✓ 23 words · 0.2 s.
- **Everywhere you type.** Any text field, in any app, with no plugin and no integration.
- **25 languages, detected on their own.** Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French,
  German, Greek, Hungarian, Italian, Latvian, Lithuanian, Maltese, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian,
  Spanish, Swedish and Ukrainian, with punctuation and capitals. Switch from one to another between dictations, with no setting to change.
- **Nothing you say is lost.** Every dictation is kept in the history; a cancelled one can be undone for 5 seconds.
- **Your words.** A vocabulary of names and terms that the model favours as it writes.

## How it works

| You do | Undertone does |
|---|---|
| Hold **fn** | Listens while the key is held, types the text when you let go |
| Double-tap **fn** | Hands-free: keeps listening until you press fn again |
| **Esc**, or ✕ on the island | Drops the dictation, with Undo for 5 s |
| **⌥M** | Opens the Notetaker |
| Click a dictation in the menu | Copies it again |

### The Notetaker

For a call or a longer thought. **⌥M** opens a note that writes itself as it is said: your microphone as *You*, what the Mac
plays as *Them*, whatever app the call is in. When Zoom, Teams, FaceTime or Meet turns its microphone on, the island offers to
take notes. Each note is saved as a Markdown file in `~/Library/Application Support/Undertone/Notes`.

## Install

Undertone is not notarized yet, so for now it is built from source. You need an Apple silicon Mac on macOS 14 or later and Xcode 26
(Swift 6.2).

```sh
git clone https://github.com/emnlmn/undertone.git
cd undertone
make install        # builds, signs and copies Undertone.app into /Applications
```

<p align="center">
  <img src=".github/assets/welcome.gif" width="540" alt="Undertone's welcome: Hold fn and speak, the two permissions, a first dictation, two more shortcuts, while the speech model downloads">
</p>

The first launch opens a short welcome that asks for the permissions and lets you try a dictation. Meanwhile the speech model
downloads (about 470 MB, once) and is compiled for the Neural Engine. Later launches load it in 0.2 s.

### Permissions

| Permission | Why |
|---|---|
| Microphone | To hear you |
| Accessibility | To notice fn in every app and to type the text |
| System Audio Recording | Only for the Notetaker, to hear the other side of a call (macOS 14.2+) |

One more setting: in **System Settings › Keyboard**, set **Press 🌐 key to** to **Do Nothing**, or macOS also opens its emoji
picker. The menu tells you when it is not.

## Privacy

Undertone goes online only to download its models from Hugging Face: the speech model on the first launch, and a small
voice-activity model the first time you take a note. After that it works offline. What it keeps, it keeps in plain files you can
read and delete:

| What | Where |
|---|---|
| History of dictations | `~/Library/Application Support/Undertone/history.json` |
| Notes | `~/Library/Application Support/Undertone/Notes/*.md` |
| Vocabulary | `~/Library/Application Support/Undertone/vocabulary.txt` |
| Models | `~/Library/Application Support/FluidAudio/Models` |

Audio is never written to disk.

## Development

```sh
make test      # unit tests of UndertoneCore
make run       # build/Undertone.app, signed, and open it
make log       # the app's log, live
```

`scripts/bundle.sh` signs with the first *Apple Development* or *Developer ID Application* identity in your keychain
(`SIGN_IDENTITY` to choose one). A stable identity keeps the permissions across rebuilds; with ad-hoc signing macOS asks again
after every build.

The binary takes a few flags for checking things without the full app:

| Flag | What it does |
|---|---|
| `--transcribe <audio file>` | Loads the model, prints the text of the file, exits |
| `--microphones` | Lists the inputs and the one a dictation would use |
| `--preview <state>` | Holds the island in one state: `hold`, `handsfree`, `writing`, `done`, `note`, `offer`… |
| `--onboarding <step> [model state]` | Opens the welcome at one step: `welcome`, `permissions`, `try`, `done` |
| `--onboarding tour` | Plays the whole welcome on its own in 13 s, with pretend permissions: the README's recording |

### Layout

| Path | What is in it |
|---|---|
| `Sources/UndertoneCore` | Pure logic, tested: the fn gesture, vocabulary, history, level meter, the call apps, the meeting transcript |
| `Sources/Undertone` | The app: `Controller` (the flow), `Engine` (FluidAudio), `Recorder`, `SystemAudio`, `Inserter`, `Hotkey`, `Overlay` (the island), `Onboarding`, `Notetaker`, `StatusMenu` |
| `Resources` | `Info.plist` (menu bar only) and the entitlements |
| `scripts/bundle.sh` | Builds and signs `build/Undertone.app`; the icon is drawn by the app from its own mark |
| `DESIGN.md` | The design system: one paper, one red, the island |

<details>
<summary><strong>How the text gets in</strong></summary>

<br>

The text is put on the pasteboard and ⌘V is posted; what the pasteboard held is put back 0.6 s later, unless something else was
copied meanwhile. The item is marked transient ([nspasteboard.org](http://nspasteboard.org)), so clipboard managers skip it. ⌘V
is posted as the key code of V on an ANSI layout: right on QWERTY, QWERTZ and AZERTY, wrong on Dvorak.

</details>

## Roadmap

- [ ] A space before the text when the cursor follows a word
- [ ] Text cleanup with a local LLM: fillers, lists, "scratch that"
- [ ] Notarized DMG and Sparkle updates
- [ ] A settings window: shortcut, model, language hint

## Contributing

Issues and pull requests are welcome. CI runs `swift test` and builds the app bundle on every pull request; please keep
`UndertoneCore` free of AppKit and audio so it stays testable.

## Credits

- [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), CC-BY-4.0
- Core ML conversion by [FluidInference](https://huggingface.co/FluidInference), CC-BY-4.0
- [FluidAudio](https://github.com/FluidInference/FluidAudio), Apache-2.0

## License

[MIT](LICENSE) © 2026 Emanuele Menon
