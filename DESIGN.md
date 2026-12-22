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
- **Slide:** spring, response 0.26, damping 0.8, for the light moving between buttons.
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
- **Note window (native, system light or dark):** 460 × 560 the first time, on the right of the screen beside the call; the
  transcript in one column, 680 wide at most. A shared screen is only a mark in the left margin, at the sentence it was
  shown before (a turn is cut there into stretches 6 apart, so it reads on); pictures shown between the same two sentences
  are one mark with their count. A click opens them large, one at a time with arrows, with their text to select and copy. Above, a filmstrip of every picture under the toolbar: the one of the part being read lit, the others at half;
  a click on a frame scrolls the transcript to it, and scrolling moves the light. The transcript follows what is said only
  while it is at the end; scrolled back, a floating "New text" button takes it there.
- **Who speaks in a note:** a name in the accent colour over each turn. A voice of the others is a button, underlined under the
  pointer; a click asks who it is, with a field and the voices already known. Its label may arrive a few seconds after its
  words: until then the sentence goes on with the one speaking, so the text is never held back.
- **Slides in the note's toolbar:** one plain button with two states, like a card's switch: off an empty frame and the
  word in grey, on the frame full and the word in `on` green. No switch inside a button, no green fill.
- **Settings (paper, 840 × 660):** five pages beside a list of 15, 42 tall, whose light slides to the one open; no Save, a
  change is made as it is chosen. Title 28, section 17, row 14 with a `dim` line of 13 where the name is not enough. Every
  section has a name and is held together by space alone: 20 inside it, 44 between two, never boxes or hairlines. A switch
  is 42 × 24: off an outline, on a full `on` track with the knob cut out in `paper`; only the switch takes the click, and
  the row never lights. Lists and buttons are the welcome's quiet pills, a little lighter under the pointer. Names are changed in place.
- **Microphone priority (Settings, Microphones):** one list, best first, connected or not: 56 tall rows 4 apart, 12 round,
  with the place in the list, the symbol of the kind, the name and one line of state. The one in use has the warm light of
  the chosen page, which slides to whoever takes over. A row is dragged from anywhere on it: it lifts, solid, at 1.02 with the
  one soft shadow; the others make room, the trackpad ticks at each place, and the light already shows who would win. Under
  Reduce Motion nothing scales or travels far, only fades. What cannot hear is dim, never red or green. A microphone that
  comes sends one ring out of its symbol.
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
- **Known voices (Settings, Voices):** three to a row, 128 wide, with only the name under it. The body takes its shape once; under the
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
