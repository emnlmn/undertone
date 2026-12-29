# Changelog

## 0.8.1 · December 29, 2026

- Fixed: in the list of notes, the light could stay on the first note while another was open.

## 0.8.0 · December 27, 2026

- **Notes from audio files.** Drop a recording on the window, or click the document with an arrow beside +. It becomes a note like the others, with the voices told apart, and it is read on your Mac. M4A, MP3, WAV and others.
- **Several recordings at once.** They are put in the order they were recorded, which you can change. Join them into one note, or make a note of each.
- **Go on with any note.** Resume records again in a note whenever it was taken, and an audio file can be added at its end. What was there stays as it is.
- **Undo.** ⌘Z and ⇧⌘Z undo and redo what you did to your notes.
- The timeline of a note is calmer: the light goes to a voice when the pointer stops on it, and fades from one to the other.
- Fixed: a long note had an empty space above its first words.
- Fixed: giving a name to a voice could bring back a note deleted meanwhile.

The first audio file can wait a few minutes at 0%: macOS is preparing the voices model.

## 0.7.0 · December 25, 2026

- **Your notes for your AI agents.** The MCP page of Settings finds the agents on this Mac (Claude Code, Claude, Codex, Cursor, Devin, Antigravity, OpenCode and others) and connects them with a click, one or all. An agent reads and searches your notes, writes a summary, a title or tags, and starts or stops a note. Undertone sends nothing anywhere; an agent that uses a model in the cloud sends there what it reads.
- **Your notes in Spotlight.** Press ⌘Space and search what was said: the note opens in Undertone. The index stays on your Mac. Turn it off in Settings, under Dictation and Notes.
- Fixed: while a note was being taken, or taken up again, what you wrote in its file (text before the transcript, tags, your own fields, the title) was lost at the next sentence.
- Fixed: the window, opened from the menu bar, could stay behind the other apps.
- In a wide window, a note and the settings stand in the middle of the page and no longer leave all the empty space on the right.
- Fixed: after a microphone failed to start, dictation could stop listening until Undertone was opened again, and keep the Mac busy.
- If a microphone gives no sound, Undertone now tells you instead of waiting.
- Fixed: in Settings, the hand that says a microphone can be dragged came only with the click.

## 0.6.1 · December 23, 2026

- Fixed: opening the welcome a second time, the sphere stood still while you spoke.

## 0.6.0 · December 23, 2026

- **A home for your notes.** One window for every note you have taken: open it from the menu with Notes…, search what was said, and start a new one from there. While you record, it stays small beside the call.
- **The shape of a conversation.** Each note is drawn from who spoke and when. Click it to go to that moment.
- **Details.** When a note began and ended, who was in it, and anything you added to its front matter.
- **Rename and tidy up.** Click a note's title to change it, name voices in older notes too, and pin the ones you go back to.
- **Find it faster.** Filter notes by conversations, slides, people or your own tags.
- **Recently Deleted.** A deleted note stays for 30 days and can be put back. Then it moves to the Mac's Trash.
- **As wide as you like.** Drag the edge of the list to make it wider or slimmer, or to put it away.
- **Light and dark.** The window follows your Mac, or stays the way you choose in Settings, under General.
- **Settings in the same window,** and a full menu bar with everything the window does.
- **Search everywhere.** ⌘K looks through every note, slide, dictation and setting at once, and opens the note at the very moment.
- **A call can join a note.** Start a note first and the call after: its sound and its slides go in the same note.
- **A simpler timeline.** One low row for the whole note, however many people speak. Point at it to see who was speaking, how much of the note is theirs, and everywhere else they spoke.
- Long notes scroll smoothly.
- **Select, copy, highlight.** Select across the whole note and mark what matters; highlights are kept in the file as `==words==`.
- **Whose voice it is, as you hear it.** While a note is taken, the sphere takes the shape of who is speaking, with their name when you have given it one, beside everybody heard so far.
- **Delete a slide.** The picture and the text read in it go for good, even while you record.
- **Slides beside the words.** The shared screen stands next to the transcript and changes as you read. Move along the note's shape to look through them, or see them all at once.
- **Your own shortcuts.** Choose the key you hold to dictate, and the ones for notes, pasting again and naming a voice, in Settings, under Shortcuts. Click one and press the new keys.
- **Who is in the room, too.** With Tell Voices Apart on in notes, the people at your microphone are told apart like those in the call. Alone, you are still *You*.
- Naming a voice in a note now reminds you that a voiceprint is biometric data, and to ask the person first.

## 0.5.0 · December 22, 2026

- **Who said what.** Undertone tells voices apart, in your notes and when several people dictate together. Name a voice once and it is recognized the next time. Only its voiceprint is kept, on your Mac, never the sound. Turn it on in Settings, under Voices.
- **Your voice takes shape.** Every voice you name is drawn as a form of its own, sculpted from its voiceprint: the same voice, the same form.
- **A new welcome.** Hold fn, speak, and watch your voice take shape. Then try a first dictation.
- **A Settings window.** Four pages: General, Dictation and Notes, Microphones, Voices.
- **Microphone priority.** Put your microphones in order in Settings, under Microphones, and Undertone uses the first one connected. It takes the place of Automatic and of the single choice.
- **Paste again.** ⌥V pastes your last dictation, in any app.
- Clearer texts in Italian.
- A website: [emnlmn.github.io/undertone](https://emnlmn.github.io/undertone/).

## 0.4.3 · December 18, 2026

- **Text Preview.** While you dictate, what you say appears above the cursor, so you can see it is understood before it is typed. You can turn it off in Settings, under Dictation.

## 0.4.2 · December 18, 2026

- **Versioned files.** Notes and history now state the version of their format, so tools that import them know what they read. Notes start with `format: 1`; the history file is now `{"version": 1, "entries": [...]}`. If you import the history, read `entries`. Histories saved before keep working.
- The note window opens at the top of the text, marks a slide next to the person speaking, and has a clearer Slides icon.

## 0.4.1 · December 18, 2026

- **Note metadata.** Each note begins with its start and end time, with time zone, its duration, and whether it is still recording.
- Slides are saved as AVIF: about a sixth of the size, just as sharp.
- A steadier slide viewer. Open any slide from the strip and page through them all.

## 0.4.0 · December 18, 2026

- **Slides.** In a call, whatever is shared on screen is kept beside the note, with its text, so you can search it and an AI can read it.
- **A new note window.** A strip of every slide, in sync with the transcript. Pause and resume the same note.
- Undertone can start a note by itself when a call begins.
- Settings on one page.

## 0.3.0 · December 16, 2026

- **Undertone speaks your language.** The app is now in English, Italian, Spanish, French and German.
- Tell Undertone which language you speak for better recognition, or leave it on Automatic.
- Smart Cleanup is off by default in dictation and offered for notes.

## 0.2.4 · December 15, 2026

- In notes, the other side of the call coming through your speakers is no longer shown as you.

## 0.2.3 · December 15, 2026

- Fixed recording when the system's default input is a virtual device, such as Microsoft Teams Audio.

## 0.2.2 · December 15, 2026

- If your microphone won't start, Undertone tries again and falls back to the default one.

## 0.2.1 · December 15, 2026

- Fixed a crash when pressing fn on macOS 15.
- The menu shows the version and tells you when an update is available.
- Smart Cleanup keeps lists on separate lines.

## 0.2.0 · December 15, 2026

- **Smart Cleanup.** Undertone removes filler words and repeats. With Apple Intelligence, it also applies your corrections and formats lists, all on your Mac.

## 0.1.0 · December 15, 2026

- **First release.** Hold fn to dictate into any app, entirely on your Mac.
- **Notetaker.** Notes of your calls, with you and the others told apart.
- Undertone notices when a call starts and offers to take notes.
