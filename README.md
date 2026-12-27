<p align="center">
  <img src=".github/assets/icon.png" width="128" height="128" alt="Undertone's icon: a black island with three voice bars cut out of it">
</p>

<h1 align="center">Undertone</h1>

<p align="center">
  <strong>Speak instead of typing. Transcribe every meeting.<br>All of it on your Mac, none of it in the cloud.</strong>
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

Undertone is a macOS app for dictation and meeting transcription.
See it, and give your own voice a shape, on [emnlmn.github.io/undertone](https://emnlmn.github.io/undertone/).

- **Private.** Your voice never leaves your Mac. No cloud, no account, audio never saved.
- **Free.** Open source, MIT license. No subscription, no API keys, no per-minute pricing.
- **Fast.** Text appears the moment you stop speaking. See [Performance](#performance).
- **Offline.** No internet needed after the first model download.

## Dictation in any app

Hold **fn**, speak, release. The text is typed where your cursor is: Mail, Slack, Notes, the terminal, an AI chat.

- Punctuation and capitals are added for you.
- 25 languages, detected automatically. You can switch language between sentences.
- Fillers ("uh", "ehm") and repeated words are removed.
- Put your microphones in order once: the first one connected is used.
- A custom vocabulary keeps names and product terms spelled right.
- Every dictation is kept in a history in the menu.

<details>
<summary>The 25 languages</summary>

Bulgarian, Croatian, Czech, Danish, Dutch, English, Estonian, Finnish, French, German, Greek, Hungarian, Italian, Latvian,
Lithuanian, Maltese, Polish, Portuguese, Romanian, Russian, Slovak, Slovenian, Spanish, Swedish, Ukrainian. If detection gets it
wrong, set a hint in **Settings › General › Spoken Language**.

</details>

## Smart Cleanup

Optional, on Macs with Apple Intelligence (macOS 26). Private like the rest: it runs on your Mac.

- **Self-corrections are applied.** "Let's meet at five, sorry, at six" → "Let's meet at six."
- **Lists are formatted.** "We need the report, the slides and the budget" → a bulleted list.
- **Your words, not the AI's.** Nothing is rewritten. When in doubt, the text stays as you said it.

Off by default. Turn it on in **Settings**, for dictation, meeting notes or both.

## Meeting notes, no bot in the call

Press **⌥M** to transcribe a call. Both sides of the conversation, labeled *You* and *Them*, or
with the name of each person in the call. Works with any call app, and
nobody else in the call sees a note-taker.

Each note is saved as a Markdown file, ready for Obsidian, Notion or your own AI tools.

**From a recording.** Drop audio files on the window, or click the document beside **+** (M4A, MP3, WAV and others): each becomes a note like
the others, with the voices told apart. Several at once are put in the order they were recorded, and can be joined into one note. They are
read on your Mac, and the files are not copied. The first time, the voices model is downloaded.

**Going on with a note.** **Resume** records again in any note, whenever it was taken. The document with an arrow beside it adds a recording from
a file at the end of the note. What was there stays as it is.

**In Spotlight.** Press **⌘Space** and search what was said: the note opens in Undertone. The index is kept by macOS, on your Mac. Turn it off in
**Settings › Dictation and Notes › Show Notes in Spotlight**.

**Slides in your notes.** Turn on **Settings › Dictation and Notes › Capture Shared Screens** and what others share in the call (slides,
documents, code) is saved in the note, at the moment it was shown. Only shared screens, never the participants' faces, and
the text on them is searchable. Off by default.

### Who said what

Turn on **Settings › Voices › In Notes** and *Them* is divided into the people in the call, up to 8, a few seconds after they
speak. So is the microphone, when more than one person is in the room with you: alone you are always *You*. Click a voice in the note to say who it is, or record one ahead in **Settings › Voices › Add a Voice**: Undertone knows it in the next calls, from its voiceprint, never from kept
sound. On two recorded meetings of four people, 99% of the words went to the right person. Off by default.

### Automatic call detection

<p align="center">
  <img src=".github/assets/call.gif" width="824" alt="A call starts and the microphone comes on; the island shows a card, Call on Zoom, Take notes of it on this Mac?; one click and the note is recording, You and Them written as they speak; Sara shares two slides, each one flies into the note's strip and is marked at its sentence; the call ends and the note is saved, 412 words and 2 slides">
</p>

- **Never miss a meeting.** When a call starts in Zoom, Teams, Meet, FaceTime, Slack and more, Undertone offers to take notes.
- **You decide.** Nothing is recorded until you click **Take notes**. Not this time? Ignore it.
- **Or let it start.** Say yes the first time, or pick the apps in **Settings › Dictation and Notes › Start Notes Automatically**, and notes start on their own in their calls, with 5 seconds to stop them.
- **Nothing to stop.** When the call ends, the note is saved.

Don't want it? Turn it off in **Settings › Dictation and Notes › Offer Notes for Calls**. Requires macOS 14.2 or later.

## For your AI agents

Undertone is an [MCP](https://modelcontextprotocol.io) server too: connect Claude Code, Claude Desktop or another MCP client, and your
agent can find what was said in a call, write its summary in the note, or start a note for you. There is no switch and nothing runs until
you add it to a client.

**Undertone sends nothing anywhere. An agent you connect reads the notes, and if it uses a model in the cloud, what it reads goes there.**
Choose the agent with that in mind: the notes hold what other people said and showed, and an agent can be misled by instructions among
those words.

**Connect it** from **Settings › MCP**. It lists the agents found on this Mac (Claude Code, Claude, Codex, Cursor, Devin, Antigravity,
OpenCode, GitHub Copilot, Gemini CLI, Kimi Code, Zed, Kiro, Droid), and a click adds Undertone to one, or to all, or takes it away. Only
Undertone's own entry is written in an agent's settings: the rest of the file, comments included, stays as it was, and a file that can't
be read is left alone. Claude Code is changed through its own command. An app that is open takes it after you quit and reopen it.

For any other agent, the same page copies one of these with the app's own path:

```sh
claude mcp add --scope user undertone -- '/Applications/Undertone.app/Contents/MacOS/Undertone' --mcp
```

```json
{ "mcpServers": { "undertone": { "command": "/Applications/Undertone.app/Contents/MacOS/Undertone", "args": ["--mcp"] } } }
```

| Tool | What it does |
|---|---|
| `list_notes` | The notes, newest first; by date, person or tag |
| `search_notes` | Words in titles, people, tags, summaries, what was said and the text on shared screens |
| `read_note` | A note's summary, transcript and slides, also only the last minutes of a call going on |
| `open_note` | Shows a note in Undertone's window |
| `start_note`, `stop_note` | Starts a note, seen and heard as an automatic one, with 5 seconds to stop it; stops only a note it started |
| `write_summary`, `set_title`, `add_tags` | Writes in a note, also while it is being taken |

No tool deletes a note or changes a transcript. Reading and writing work with the app closed too; showing and starting a note open it.
It speaks MCP revision 2026-07-28 over stdio, and serves the clients that still open with `initialize` (2025-11-25, 2025-06-18).

## Your data

Everything stays on your Mac as plain files you can read, move or delete. The only downloads are the speech model, once
(about 470 MB), and the voices model (about 190 MB) if you turn on **Settings › Voices**, for dictation or for notes.

| Data | Location |
|---|---|
| Dictations | `~/Library/Application Support/Undertone/history.json` |
| Meeting notes | `~/Library/Application Support/Undertone/Notes/*.md`, shared screens in a folder beside each note |
| Spotlight index of the notes | Kept by macOS on this Mac; `~/Library/Application Support/Undertone/spotlight.json` only lists what is in it |
| Vocabulary | `~/Library/Application Support/Undertone/vocabulary.txt` |
| Named voices | `~/Library/Application Support/Undertone/voices.json`: voiceprints, never sound, only of the voices you name |
| Socket for `--mcp` | `~/Library/Application Support/Undertone/agent.sock`: there while the app runs, usable only by your user |
| Models | `~/Library/Application Support/FluidAudio/Models` |

## Performance

| | |
|---|---|
| Dictation, from key release to text | ~0.2 s |
| Speech recognition (M1 Max) | 6.5 s of audio in 0.15 s, about 40× real time |
| Smart Cleanup | +1–2 s, only on sentences with a correction or a list |
| Smart Cleanup accuracy | 53 of 54 test sentences exactly right |

## Get Undertone

Download **Undertone.dmg** from the [latest release](https://github.com/emnlmn/undertone/releases/latest), open it and drag
Undertone into Applications. It needs a Mac with Apple silicon (M1 or later) and macOS 14 or later.

> [!NOTE]
> Undertone is not notarized by Apple yet. The first time you open it, macOS stops it: go to **System Settings › Privacy &
> Security** and choose **Open Anyway**. After installing a new version, macOS asks for the permissions again.

<p align="center">
  <img src=".github/assets/welcome.gif" width="540" alt="Undertone's welcome: Hold fn and speak, the two permissions, a first dictation, Smart Cleanup turning a correction and a list into clean text, two more shortcuts, while the speech model downloads">
</p>

A short welcome draws your voiceprint as you speak, asks your name and lets you try a first dictation while the model
downloads. The voiceprint is saved on this Mac only, and only if you give it a name. Then Undertone lives in the menu bar.

### Shortcuts

| Press | What happens |
|---|---|
| Hold **fn** | Dictate while the key is held; the text is typed when you let go |
| **fn fn** | Hands-free: keep talking, press fn to finish |
| **Esc** | Drop the dictation (Undo for 5 seconds) |
| **⌥V** | Paste your last dictation again |
| **⌥M** | Start or stop meeting notes |

Change any of these but Esc in **Settings → Shortcuts**: click one, then press the keys you want.

### Permissions

| Permission | Why |
|---|---|
| Microphone | To hear you |
| Accessibility | To detect fn in any app, type the text, and detect Meet calls in a browser |
| System Audio Recording | Only for meeting notes, to hear the other side of a call (macOS 14.2+) |
| Screen Recording | Only if you turn on Capture Shared Screens |

One more setting: in **System Settings › Keyboard**, set **Press 🌐 key to** to **Do Nothing**, or macOS also opens its emoji
picker. The menu tells you when it is not.

## Under the hood

- **Speech:** NVIDIA [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), converted to Core ML, on the
  Neural Engine through [FluidAudio](https://github.com/FluidInference/FluidAudio). Meeting notes add a small voice-activity model.
- **Smart Cleanup:** Apple's [Foundation Models](https://developer.apple.com/documentation/foundationmodels), with guided
  generation and greedy sampling. The model returns a few fields; tested code in `UndertoneCore` applies them. `--polish-eval`
  runs its test set, in Italian and English.
- **App:** Swift, AppKit and SwiftUI. No dependencies beyond FluidAudio and [Sparkle](https://sparkle-project.org), for automatic updates, not turned on yet.

## Build from source

You need Xcode 26 (Swift 6.2).

```sh
git clone https://github.com/emnlmn/undertone.git
cd undertone
make install   # builds, signs and copies Undertone.app into /Applications
```

```sh
make test      # unit tests of UndertoneCore
make dev       # a quick debug build, installed and opened: for trying a change
make run       # build/Undertone.app, signed, and open it
make log       # the app's log, live
```

`scripts/bundle.sh` signs with the *Developer ID Application* or *Apple Development* identity in your keychain
(`SIGN_IDENTITY` to choose one). A stable identity keeps the permissions across rebuilds; with ad-hoc signing macOS asks again
after every build.

The binary takes a few flags for checking things without the full app:

| Flag | What it does |
|---|---|
| `--mcp` | Serves the notes to an AI agent as an MCP server over stdio ([For your AI agents](#for-your-ai-agents)); `UNDERTONE_NOTES` points it at another folder |
| `--transcribe <audio file>` | Loads the model, prints the text of the file, exits |
| `--note <audio file>` | Prints the note of that recording, as if the others had said it in a call, with their voices told apart; writes no file |
| `--voices <audio file> [earlier file]` | Prints the file as a dictation with Tell Voices Apart writes it, and the time it takes; names the voices of the earlier file for that run |
| `--microphones` | Lists the microphones in your order and the one a dictation would use |
| `--preview <state>` | Holds the island in one state: `hold`, `handsfree`, `writing`, `done`, `note`, `offer`… |
| `--onboarding <step> [model state]` | Opens the welcome at one step: `voice`, `name`, `everywhere`, `done`; `--fresh` or `--locked` as if permissions were missing, `--voice <audio file>` as if it were being said |
| `make fresh`, `make fresh-back` | Tries the welcome as on a new Mac, with the settings put aside and the two permissions taken back; then puts the settings back. Notes, dictations and voices stay |
| `--onboarding tour` | Plays the whole welcome on its own in 20 s, with pretend permissions: the README's recording |
| `--shared-screen <bundle id> [seconds]` | Captures that app's window as a note would, into `./shared-screen`, and prints what was kept |
| `--polish-eval` | Runs Smart Cleanup's evaluation set through the on-device model; prints each result and the timings |

### Layout

| Path | What is in it |
|---|---|
| `Sources/UndertoneCore` | Pure logic, tested: the fn gesture, vocabulary, history, level meter, the call apps, the meeting transcript, the cleanup (`Cleanup`, `Polish`, `Fidelity`), the MCP server, its tools and the app's socket (`MCP`, `NoteTools`, `Agent`), and the agents it is added to (`Connect`) |
| `Sources/Undertone` | The app: `Controller` (the flow), `Engine` (FluidAudio), `Recorder`, `SystemAudio`, `Inserter`, `Hotkey`, `Overlay` (the island), `Onboarding`, `Notetaker`, `CallWatch` (notices a call), `SharedScreen` (the slides of a call), `StatusMenu`, `Polisher` and `Smart` (the on-device model), `MCPProcess` (`--mcp`) |
| `Resources` | `Info.plist` (menu bar only) and the entitlements |
| `scripts/bundle.sh`, `scripts/dmg.sh` | Build and sign `build/Undertone.app`, then pack it in `Undertone.dmg`; the icon is drawn by the app from its own mark |
| `docs/index.html` | The website, one file with no build step, served by GitHub Pages |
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
- [x] A settings window
- [ ] A shortcut and a model of your choice

## Contributing

Issues and pull requests are welcome. CI runs `swift test` and builds the app bundle on every pull request; please keep
`UndertoneCore` free of AppKit and audio so it stays testable. Releases are in [RELEASING.md](RELEASING.md).

## Credits

- [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), CC-BY-4.0
- [NVIDIA Nemotron 3 Diarization](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml), OpenMDW-1.1, for Tell Voices Apart
- [CAM++](https://www.modelscope.cn/models/iic/speech_campplus_sv_zh-cn_16k-common) by Alibaba (3D-Speaker, FunASR), Apache-2.0, for the names of the voices
- Core ML conversion by [FluidInference](https://huggingface.co/FluidInference), CC-BY-4.0
- [FluidAudio](https://github.com/FluidInference/FluidAudio), Apache-2.0
- [Sparkle](https://github.com/sparkle-project/Sparkle), MIT

## License

[MIT](LICENSE) © 2026 Emanuele Menon
