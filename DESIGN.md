---
name: Undertone
description: A dark island at the top of the screen that listens, and stays out of the way when it does not.
colors:
  paper: "#050505"        # Color(white: 0.02): every card, the island, the hint
  ink: "#FFFFFF"          # text and symbols on paper
  dim: "#FFFFFF8F"        # white at 0.56: elapsed time, secondary labels
  quiet: "#FFFFFF99"      # white at 0.60: a card's sentence
  light: "#EDEBE3"        # (0.93, 0.92, 0.89): the answer's fill in a card, warm off-white
  tile: "#F0EEEB"         # (0.94, 0.935, 0.92): the app icon's ground
  record: "#FF453B"       # (1, 0.27, 0.23): only for a note that is recording
  on: "#3DDB8C"           # (0.24, 0.86, 0.55): only for a switch that is on (the offer's Slides)
  lit: "#FFFFFF21"        # white at 0.13: the light under the pointer
  ring: "#FFFFFF38"       # white at 0.22: an empty ring or track
typography:
  family: "SF Pro (system), no second face"
  title: { size: 13.5, weight: semibold }
  body: { size: 13, weight: regular }
  hint: { size: 12, weight: regular, key: bold }
  figure: { size: 11.5, weight: medium, numerals: monospaced }
rounded:
  island: 12              # the island's lower corners, its upper corners flare into the screen edge
  card: 16
  answer: 8
  light: 13               # the pointer's light, 26 tall
  capsule: full
spacing:
  island-height: 32
  button: 20
  gap: 10
  clearance: 10
  card-width: 340
  card-padding: "12 12 14 16"
components:
  island: "Overlay.swift: IslandShape, PillView"
  card: "Overlay.swift: Card, CloseRing, CardButton"
  hint: "Overlay.swift: HoverHint"
  mark: "Mark.swift: the capsule with its bars cut out"
---

# Undertone

## Overview

**North star: the island.** Undertone is a near-black shape that grows out of the top of the screen when it listens and
shrinks back into it when it is done. Everything Undertone shows is made of the same flat paper: no rim, no glass, no
gradient. It is quiet by default and exact when it speaks: a word count, a time, one sentence, one answer.

The world is dark on purpose. It sits over every app the owner uses, light or dark, and must read as one object above
them, the way the Mac's own notch does.

**The window is the exception.** The notes and the settings are read for minutes, not glanced at, so their window follows the Mac, or
the choice in Settings: dark, or the same sheet turned over, near-black ink on the warm off-white. Every colour is a token of `Style`
with both values; none is written in place. In light, `on` and `record` are deeper, to be read on paper, and the voiceprint is printed
in ink: its threads swell in the shade instead of in the light. The island, its cards, the caret line and the welcome stay dark.

**The One Paper Rule.** Every surface of Undertone is `paper`. A second tone is the lit state under the pointer
(`lit`), never a second surface.

**The One Red Rule.** `record` means a note is recording, and nothing else. Errors, warnings and stop buttons are white.

**The One Green Rule.** `on` means a switch in a card is on, and nothing else: its mark and word turn green, the mark with a
faint glow of its own colour, in the same move as the mark's own change. Only the track of a
switch in Settings is filled with it, where a row of them must be read at a glance. Never success or "ready".

## Colors

- `paper` carries everything. Text on it is `ink`; what matters less is `dim` or `quiet`, never a grey hue.
- `light` is the only filled button: an answer in a card, a warm off-white with black text.
- `tile` is the icon's ground, the one light surface, so the black island reads on the Dock.
- Outlines are rings and tracks in `ring`; there are no hairline boxes.

## Typography

The system face only, in four sizes between 11.5 and 13.5 pt. Weight does the hierarchy: a semibold title over a regular
sentence. Keys are named in bold beside their action ("Dictate **fn**", "Start Notetaker **⌥M**"), never in boxes.
Figures that change (elapsed time, counts) use monospaced digits.

## Layout

The island hangs from the top edge, centred on the notch when there is one: height 32, buttons 20, the island's lower
corners 12 round and its upper corners flaring 6 into the screen edge. Cards drop 10 below it, 340 wide, 16 round. A
hint sits under the half of the island the pointer is on.

## Elevation

Things that float over other apps carry one soft shadow: black at 0.4, radius 12 to 16, 5 to 6 down. Nothing at rest
inside a window has a shadow.

## Motion

- **Shape:** spring, response 0.3, damping 0.86: quick, settling without a bounce.
- **Slide:** spring, response 0.26, damping 0.8, for the light moving between buttons. Only the light moves: the words under it stay still, so a
  choice never changes their weight or size, only their colour.
- **Fade:** ease-out 0.15 s.
- **Focus:** content arrives out of a 5 pt blur at 0.94 scale and leaves the same way.
- Every repeating motion stops under Reduce Motion; the state is still shown.

## Components

- **Island:** the mark made large. At rest a short dark bar; listening, the voice as bars; done, ✓ and the count.
- **Card:** a title with a mark, a sentence, a ✕ in a ring that is the card's time running out, one answer on the right.
- **Fields in a card:** one per new voice, 30 tall, 8 round, filled with `lit`, brighter under the pointer, no border;
  `light` with black text while it has the keyboard. Above each, what the voice said in `dim`. The card takes the keyboard
  only for a click in a field or ⌥N; then Tab goes round the fields, Return saves, Esc closes, and the ring around ✕ goes,
  since nothing runs out while a name is being written.
- **Time running out:** one sign only, the ring around ✕: 28 on a card, 22 at the end of a line with an action. Never a
  draining fill, a bar or a countdown in words.
- **Switch in a card:** a mark and a word, no box: dim when off, `on` green when on, the `lit` light under the pointer
  (Slides: a slide in viewfinder corners that close on it).
- **One window (paper, 1040 × 720, or 460 × 620 beside a call; each size keeps its own place):** a list of 288 and its page. The list's
  edge is dragged from 232 to 420 and stays where it is left; pushed well past the slimmest it puts the list away, and two clicks bring back 288. The list has
  three shelves: the notes, Recently Deleted and Settings. The last two are one step in, from the foot of the notes, and slide in from the
  right; "‹ Notes" stands in the row at the top. Esc goes back one step.
- **What scrolls (in the window):** the list stops short of what is above it and goes out in a fade once there is something above; the
  scroller is always over the content, never a column that pushes the rows out of line with it.
- **Finding a note:** there is one search. The glass over the list opens it, and beside it is the filter. The filter is a menu with counts, and offers only what there is: conversations or
  just you, with slides, people, the owner's `tags`. What is on shows as a capsule over the list, and a click takes it off. Pinned
  notes stand first, in a group of their own.
- **Notes:** the light of the chosen row slides between rows. From the menu it opens wide with nothing chosen; a note that starts opens it narrow, where the list
  is behind the button beside the window's own. Rows are 56 tall: the name, or the first thing said, over the time, the length and the note's
  shape. Above them the note being recorded, when there is one.
- **Shape of a note (`Trace`):** its time from left to right in one low row (24, 18 when narrow): bars in `light` for how much was said, whoever
  said it, a dot where nobody spoke. Never a row for each voice. Always drawn from the transcript, never decoration. In the list it tells notes
  apart; over a note the part on screen is lit and the rest dim. The pointer says when, who and how much of the note is theirs, and lights
  their part of every bar; a click goes there.
- **Note page:** the title is changed in place. Under it one `dim` line, and behind it the details: the front matter in words, the owner's own
  keys as written, and the voiceprint of everyone known. Text 15 on lines of 680 at most.
  The transcript follows what is said only while it is at the end; scrolled back, a "New text" button takes it there. Searched words are
  marked black on `light`.
- **Column:** the note and the settings have the same one, 680 wide with 40 at its sides (24 when narrow). In a wider page it stands in the
  middle, a note together with its picture: never all the spare room on one side.
- **Shared screens in a note:** one time, drawn once. Under the note's shape a thin line is cut in chapters, one for each picture, from when it
  came up to the next; the one of the part being read is lit. That picture stands beside the words, the only one on the page: it changes as
  one reads, and follows the pointer along the shape. Before the first one it waits, dimmed. Under 620 of page it is a small frame at the end of
  the shape. "Text | Slides" in the row at the top turns the page into all the pictures at once, each over the first words said meanwhile.
  Opened, a picture grows from where it was and takes the page, over what was said meanwhile and the text read in it, each only if there is any.
  ← and → turn, Esc goes back; the words move only if another picture was turned to. A picture has the faintest edge, since a white screen has none.
- **The row at the top, over the list:** what is done with all the notes: filter, search, new note, as symbols, so the list begins right under it. Over
  the page it is never about them.
- **The row at the top, over the page:** it is about what is on the page, and changes with it: the note's own actions; or the picture's, and nothing of the
  note. Once the words have gone up, the note's name comes into it. A note being taken always shows its time and the way to end it, whatever is open.
- **Note from Audio:** the document with an arrow beside New Note opens a card in the middle of the window: `paper` with a hairline, no shadow, the page
  at a quarter of its strength behind it. The calm sphere, a sentence, one answer. A file held over the window opens the same card, or finds
  it open: the sphere lights up and bounces once, and nothing moves under the pointer. In a low window the sphere gives way to the words.
  Several recordings take the sphere's place as a list in the order they were made, with two answers: one note, or a note each.
  From a note's own row the same card adds to that note, and says its name.
- **The search over everything (⌘K):** a panel under the row at the top, `raised` with a hairline and no shadow, over the page at a quarter of its
  strength. One field; under it what was found by kind, five of each and two from any one note, with the words found in semibold. The light
  goes up and down with the arrows. A result opens the note at that moment, with its words marked; a dictation is copied. Empty, it has the
  last notes.
- **Nothing open, or nothing said yet:** the calm sphere. It lights as the pointer comes to "Start Note", and while a note has no words
  it moves with the microphone. From the first words it is in the bottom right corner of the page, 64 wide (52
  beside a call), and never moves from there: a voice, of anyone in the note, bends it in broad lobes, silence makes it round again. A voice not known yet shapes it little by
  little, the more it says; the moment it turns out to be somebody there is one small soft bounce, once for each person, and the name comes small under it.
  A known voice has the same form as in Settings. Beside it, from the second voice on, is everybody heard so far, 26 wide and still, dim but the one speaking. Changing shape with a
  voice is all it ever says; it does not travel, point or measure.
- **Who speaks in a note:** a name in semibold over each turn. A voice of the others is a button, underlined under the pointer; a click asks
  who it is, with a field and the known voices, each with its body. Its label may arrive a few seconds after its words: until then the
  sentence goes on with the one speaking, so the text is never held back.
- **Slides, while recording:** always there, call or not: a call that begins later goes into the note already open. A card's switch: off an empty frame and the word dim, on the frame full and both in `on`.
- **Words in a note:** one text, selected across turns. When a selection is let go a small bar comes over it: Highlight (⇧⌘H) and Copy. A highlight is a soft
  light behind the words, `light` at 24%, never a colour; the words found by a search stay black on `light`. In the file it is `==words==`.
- **Deleting a slide:** from its own menu, from the row at the top when it is large, or ⌘⌫. It is asked, since it is for good: picture and text go
  from the disk at once, not into the Trash. What was said stays.
- **Throwing a note away:** no question asked: it goes to Recently Deleted, and the foot of the list offers Undo for 8 s. There it stays 30 days,
  each row saying how many are left, to be read and put back; then it moves to the Mac's Trash. Undertone never destroys a note.
- **Menu bar:** there while the window is open, in macOS's own words and order. Everything the window does is in it, and it is the one place
  that holds the keys.
- **Settings (in the window):** five pages on lines of 600 at most, beside a list of 14, 40 tall, whose light slides to the one open; no Save, a
  change is made as it is chosen. Title 28, section 17, row 14 with a `dim` line of 13 where the name is not enough. Every
  section has a name and is held together by space alone: 20 inside it, 44 between two, never boxes or hairlines. A switch
  is 42 × 24: off an outline, on a full `on` track with the knob cut out in `paper`; only the switch takes the click, and
  the row never lights (the agents, below, are the exception). Lists and buttons are the welcome's quiet pills, a little lighter under the pointer. Names are changed in place.
- **Microphone priority (Settings, Microphones):** one list, best first, connected or not: 56 tall rows 4 apart, 12 round,
  with the place in the list, the symbol of the kind, the name and one line of state. The one in use has the warm light of
  the chosen page, which slides to whoever takes over. A row is dragged from anywhere on it, and the open hand says so as soon as the pointer is there: it lifts, solid, at 1.02 with the
  one soft shadow; the others make room, the trackpad ticks at each place, and the light already shows who would win. Under
  Reduce Motion nothing scales or travels far, only fades. What cannot hear is dim, never red or green. A microphone that
  comes sends one ring out of its symbol.
- **Agents (Settings, MCP):** one row for each agent on the Mac, 56 tall, 4 apart, 12 round, with its icon, the name, one line of state
  and a switch: green down the column is who has the notes. The whole row takes the click and lights under the pointer, 12 past
  the column on each side, so that icons and switches stay in line with the rest of the page. While it changes, a spinner
  stands where the switch was.
- **Shortcuts (Settings, Shortcuts):** one row for each action, 64 tall, 4 apart, with its keys at the end, drawn as keys: a flat face
  on its own thickness, 3 deep. This page is the one place, with the welcome's list, where keys are drawn and not only named. They
  are the real ones: pressed on the keyboard, the face goes down and turns `light`. A click lights the row with the warm light,
  which slides to another row if that one is clicked; an empty key breathes until one is pressed, and the keys held are shown
  as they go down. One that cannot be used shakes once, says why in the row's own line, never in red, and the row goes on
  listening. Esc, a click elsewhere or another window give up. Under Reduce Motion nothing shakes or breathes.
- **Voiceprint, a body:** a person's voice is a solid form that its own 192 numbers push out and dig in: the same voice, the same
  form. It is engraved in `light` with fine threads, rings round its first pole: thick where the light falls from the upper left,
  almost gone in the shade, as on a banknote. The weight of the line does the shading: no gradient, no glass, no second colour.
  Not yet a voice, it is a dim calm sphere. Fewer and thicker threads on a small one, so they never turn into grey. It is never
  decoration for something that is not that voice.
- **Known voices (Settings, Voices):** as many to a row as fit, 128 wide, with only the name under it. The body takes its shape once; under the
  pointer it speaks and turns; still otherwise. No box until the name is pointed at, and "…" with the rest at the corner, there with
  the pointer.
- **The welcome:** four moments round one figure, the owner's voiceprint, which stays on stage and changes size as the words under
  it change. It opens on a question, answered by holding fn and speaking; the calm sphere draws in and lights up at the
  press itself, then the voice takes shape from the pole outwards, and its sound runs along the threads. Letting go early loses nothing. A permission is
  asked only when what it is for has been seen. Every step can be skipped. "Step 3 of 4" is always on top, and only the last
  step says it is finished. A dictation tried there shows in the figure, not in the island.
- **Add a Voice (Settings):** the first card among the known voices, the calm sphere with a plus; it opens the welcome's figure in a
  sheet, for another person.
- **Pills and switches:** the welcome and Settings share them: `PrimaryButton`, `QuietButton`/`SmallLabel`, `SwitchTrack`.
- **Held down:** nothing changes while the mouse is down, on a row or a button: no fade, no shrinking. There is the light under the pointer,
  and the change itself when it is let go.
- **Whose window it is (Settings):** at the foot of the list, the mark, "Undertone" and the version.
- **Voices model on its way (Settings):** just above it, under every page, in a place kept for it: four rings that never settle, lit from
  the middle out as it downloads, crossed by a wave as it is prepared, still for 2 s once ready, then gone. What a page says
  never changes with it, so nothing moves under the pointer.
- **Settings' descriptions:** one line under every setting and section that its name does not explain: what it does, verb
  first, present tense, a full stop, two short sentences at most.
- **Hint:** a capsule of paper with one line: the action and its key.
- **Mark:** a capsule with three bars cut out (five while recording); template in the menu bar, black on `tile` as the
  icon.

## Do's and don'ts

- Do name the action and its key in one line. Don't explain a control in a sentence when its label can.
- Do let the voice be the only thing that moves while listening.
- Don't add a second accent colour, a border, or a gradient.
- Don't use red for anything but a recording note.
