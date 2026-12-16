<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="Undertone's icon: a black island with three voice bars cut out of it">
</p>

<h1 align="center">Undertone</h1>

<p align="center">
  <strong>Speak instead of typing. Keep every meeting in writing.<br>All of it on your Mac, none of it in the cloud.</strong>
</p>

<p align="center">
  <a href="https://github.com/emnlmn/undertone/releases/latest"><img src="https://img.shields.io/github/v/release/emnlmn/undertone?include_prereleases&label=download&color=000000" alt="Download the latest release"></a>
  <a href="https://github.com/emnlmn/undertone/actions/workflows/ci.yml"><img src="https://github.com/emnlmn/undertone/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-only-000000" alt="Apple silicon only">
  <img src="https://img.shields.io/badge/runs-100%25%20on%20device-2ea44f" alt="Runs 100% on device">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
</p>

<p align="center">
  <img src=".github/assets/island.png" width="824" alt="The island at the top of the screen: listening, reading, 23 words typed in 0.2 seconds, and a note being taken">
</p>

You think faster than you type. Most of what you write in a day, the reply, the message, the prompt to a coding agent, you could
have said in a third of the time. And the things said in meetings are gone an hour later, unless someone took notes.

The tools that fix this listen in the cloud: your voice, your calls, your clients' names, on someone else's server, for a monthly
fee. **Undertone does it all on your Mac.** Free, open source, and it works with the Wi-Fi off.

## Dictation, in every app

Hold **fn**, say it, let go. The words appear wherever your cursor is: Mail, Slack, Notes, a document, the terminal, a chat with
an AI. No app to switch to, no window to copy from.

- **Faster than typing.** A sentence is written in about 0.2 seconds after you let go. The island at the top of the screen tells
  you how many words went in and how long it took.
- **Written properly.** Punctuation and capitals included, no "comma" or "full stop" to say.
- **25 languages, no setting needed.** An optional hint is in the menu: Spoken Language. Undertone recognises the language you speak, so you can write in Italian, then English, then
  French without touching anything: Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Greek,
  Hungarian, Italian, Latvian, Lithuanian, Maltese, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Spanish, Swedish
  and Ukrainian.
- **Your names, spelled right.** Give it the people, products and terms you use, and it favours them as it writes.
- **Hands-free when you need it.** Tap fn twice to keep talking without holding a key; tap once more to finish.
- **Without the ums.** Fillers and stammered repeats ("ehm", "uh", "the the") are dropped before the text goes in.
- **Nothing is lost.** Every dictation is kept, the latest a click away in the menu. Cancelled one by mistake? Undo.

## Smart cleanup, with Apple Intelligence

Speak the way you talk. Turn on **Smart Cleanup** and Undertone tidies what you meant to write:

- **Corrections are applied.** "Let's meet at five, sorry, at six" becomes "Let's meet at six." "Alle 5, anzi alle 6" becomes
  "alle 6".
- **Lists become lists.** "For Monday we need the report, the slides and the budget" is written as a bulleted list; "first…
  second… third…" as a numbered one.
- **Your words, not a rewrite.** The model never writes the text. It only says whether you corrected yourself and whether you
  listed things; Undertone then cuts and lays out your own words, and leaves the text as you said it when anything is unclear.
  "Not bad, actually great" stays as it is, and so do names mentioned in passing.

It runs on Apple's on-device model, so it stays on your Mac like everything else. It needs a Mac with Apple Intelligence
(macOS 26), and a sentence with a correction or a list takes a second or two longer to appear: a plain sentence is typed at once, and
after 4 seconds the text goes in as it is. Off by default: the welcome offers it, and **Settings** has a switch for dictation
and one for meeting notes.

## Meeting notes, without a bot in the call

Press **⌥M** and Undertone writes down the conversation as it happens: what you say, and what the others say through your
speakers, in two voices, *You* and *Them*. It works with any call app, Zoom, Teams, Meet, FaceTime, Slack, because it listens to
the Mac, not to the meeting. No bot joins, nobody gets an invite from a note-taker.

When a call starts, the island notices and offers to take notes. When it ends, the note is a plain Markdown file you own, ready for
Obsidian, Notion or your own AI.

## Local first, private by design

|  | Undertone | Cloud dictation and note-takers |
|---|---|---|
| Where your voice is read | On your Mac's Neural Engine | On their servers |
| Your audio | Never written to disk | Uploaded to their servers |
| Account | None | Required |
| Works offline | Yes | No |
| Price | Free, open source | Usually a subscription |

Undertone goes online for one thing: downloading its models, once (about 470 MB). Everything it keeps is a plain file on
your Mac that you can read, move or delete.

| What | Where |
|---|---|
| Your dictations | `~/Library/Application Support/Undertone/history.json` |
| Your meeting notes | `~/Library/Application Support/Undertone/Notes/*.md` |
| Your vocabulary | `~/Library/Application Support/Undertone/vocabulary.txt` |
| The models | `~/Library/Application Support/FluidAudio/Models` |

## Get Undertone

Download **Undertone.dmg** from the [latest release](https://github.com/emnlmn/undertone/releases/latest), open it and drag
Undertone into Applications. It needs a Mac with Apple silicon (M1 or later) and macOS 14 or later.

> [!NOTE]
> Undertone is not notarized by Apple yet. The first time you open it, macOS stops it: go to **System Settings › Privacy &
> Security** and choose **Open Anyway**.

<p align="center">
  <img src=".github/assets/welcome.gif" width="540" alt="Undertone's welcome: Hold fn and speak, the two permissions, a first dictation, Smart Cleanup turning a correction and a list into clean text, two more shortcuts, while the speech model downloads">
</p>

A short welcome asks for two permissions, lets you try your first dictation while the speech model downloads and, on a Mac with
Apple Intelligence, offers Smart Cleanup. After that,
Undertone lives in the menu bar.

### Shortcuts

| Press | What happens |
|---|---|
| Hold **fn** | Dictate while the key is held; the text is typed when you let go |
| **fn fn** | Hands-free: keep talking, press fn to finish |
| **Esc** | Drop the dictation (Undo for 5 seconds) |
| **⌥M** | Start or stop meeting notes |

### Permissions

| Permission | Why |
|---|---|
| Microphone | To hear you |
| Accessibility | To notice fn in every app and to type the text |
| System Audio Recording | Only for meeting notes, to hear the other side of a call (macOS 14.2+) |

One more setting: in **System Settings › Keyboard**, set **Press 🌐 key to** to **Do Nothing**, or macOS also opens its emoji
picker. The menu tells you when it is not.

## Under the hood

Speech is read by NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), converted to Core ML and
run on the Neural Engine through [FluidAudio](https://github.com/FluidInference/FluidAudio). On an M1 Max, 6.5 seconds of speech
is read in 0.15 seconds. The meeting notes also use a small voice-activity model, downloaded the first time you take one. The app
is Swift, AppKit and SwiftUI, with no dependencies beyond FluidAudio. Smart Cleanup uses Apple's
[Foundation Models](https://developer.apple.com/documentation/foundationmodels) framework, with guided generation and greedy
sampling: the model answers a few fields, and tested code in `UndertoneCore` applies them. `--polish-eval` scores it on 54
sentences in Italian and English, 15 of them never shown to the model while it was tuned: 53 come out exactly right.

## Build from source

You need Xcode 26 (Swift 6.2).

```sh
git clone https://github.com/emnlmn/undertone.git
cd undertone
make install   # builds, signs and copies Undertone.app into /Applications
```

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
| `--onboarding <step> [model state]` | Opens the welcome at one step: `welcome`, `permissions`, `try`, `polish`, `done` |
| `--onboarding tour` | Plays the whole welcome on its own in 18 s, with pretend permissions: the README's recording |
| `--polish-eval` | Runs Smart Cleanup's evaluation set through the on-device model; prints each result and the timings |

### Layout

| Path | What is in it |
|---|---|
| `Sources/UndertoneCore` | Pure logic, tested: the fn gesture, vocabulary, history, level meter, the call apps, the meeting transcript, the cleanup (`Cleanup`, `Polish`, `Fidelity`) |
| `Sources/Undertone` | The app: `Controller` (the flow), `Engine` (FluidAudio), `Recorder`, `SystemAudio`, `Inserter`, `Hotkey`, `Overlay` (the island), `Onboarding`, `Notetaker`, `StatusMenu`, `Polisher` and `Smart` (the on-device model) |
| `Resources` | `Info.plist` (menu bar only) and the entitlements |
| `scripts/bundle.sh`, `scripts/dmg.sh` | Build and sign `build/Undertone.app`, then pack it in `Undertone.dmg`; the icon is drawn by the app from its own mark |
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
- [x] Text cleanup on device: fillers, corrections, lists
- [ ] Smart Cleanup without Apple Intelligence, for macOS 14 and 15
- [ ] Notarized builds and automatic updates
- [ ] A settings window: shortcut, model (the language hint is in the menu: Spoken Language)

## Contributing

Issues and pull requests are welcome. CI runs `swift test` and builds the app bundle on every pull request; please keep
`UndertoneCore` free of AppKit and audio so it stays testable. A tag `v*` builds `Undertone.dmg` and publishes it as a release
([release.yml](.github/workflows/release.yml)).

## Credits

- [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), CC-BY-4.0
- Core ML conversion by [FluidInference](https://huggingface.co/FluidInference), CC-BY-4.0
- [FluidAudio](https://github.com/FluidInference/FluidAudio), Apache-2.0

## License

[MIT](LICENSE) © 2026 Emanuele Menon
