# Product

<!-- impeccable:product-schema 1 -->

## Platform

macos

Native macOS app (Swift, AppKit and SwiftUI), menu bar only. None of the schema's values (`web`, `ios`, `android`, `adaptive`) fits; Apple's macOS conventions apply.

## Users

People who write all day on a Mac and would rather say it: messages, mail, documents, prompts to coding agents, notes. They dictate into whatever field is in focus, in any app, many times an hour, often in Italian and English. The first user is the author, who works with the lid closed and an iPhone as microphone.

## Product Purpose

Dictation anywhere on the Mac that never leaves the Mac. Hold fn, speak, let go: the text is typed into the field in focus. The Notetaker (⌥M) keeps longer speech as notes instead of typing it. Success: dictation is faster than typing, trusted enough to use without looking, and nothing said is lost (every dictation is kept in the history).

## Positioning

Wispr Flow and Superwhisper are the reference products. Undertone's difference is the mechanism: the speech is read on the Mac's Neural Engine (NVIDIA Parakeet TDT 0.6B v3 through FluidAudio), so no audio leaves the Mac, there is no account and no subscription, and a sentence is read in a fraction of a second (measured: 6.5 s of speech in 0.15 s on an M1 Max). Open source.

## Operating Context

- Lives at the bottom of the screen, over every app and Space, and in the menu bar; never takes focus from the field being dictated into.
- Used in bursts all day, so every state is seen hundreds of times.
- Lid closed (clamshell) with an external display and an iPhone microphone through Continuity is a real setup, not an edge case.

## Capabilities and Constraints

- Hold fn to dictate; double-tap fn or click the pill for hands-free; Esc, ✕ or a lone tap cancels, with Undo for 5 s.
- Notetaker on ⌥M: notes as Markdown files in `~/Library/Application Support/Undertone/Notes`.
- One window for the notes and the settings, light or dark: every note, searchable, filtered, pinned, with its details; opened from the menu, or beside the call when a note starts.
- A deleted note stays 30 days in `~/Library/Application Support/Undertone/Deleted Notes`, then moves to the Mac's Trash.
- Every shortcut can be changed in Settings; dictation can be one key held (fn, a right-hand ⌘ ⌥ ⌃, an F key) or a combination.
- AI agents, connected by the owner over MCP (`Undertone --mcp`) with a click in Settings, list, search and read the notes, write a summary, title or tags, show a note, and start or stop one of their own. Undertone sends nothing anywhere; an agent that uses a model in the cloud sends there what it reads.
- Vocabulary file of names the model favours; history of every dictation; microphone priority (an ordered list; the first one connected is used, never the built-in one with the lid closed).
- 25 European languages; punctuation and capitals from the model.
- Undecided: text cleanup with a local LLM; a settings window.

## Brand Commitments

- Name: Undertone. Chosen by the owner; English.
- Look: the category's standard, chosen by the owner on 2026-12-14 over three own identities: a small dark capsule with a light rim floating just above the bottom of the screen, opening into white voice bars.
- Rejected so far: an amber sine line floating at the bottom of the screen at rest (the orange read as foreign to the screen, and the line over the status bar read as a glitch rather than an object).
- At rest it stays small (40 × 8 pt), opening on hover or when fn is pressed.

## Evidence on Hand

- Measured on the owner's M1 Max: model load 75 s the first time (download and Neural Engine compile), 0.2 s after; 6.5 s of Italian speech read in 0.15 s.
- No users, testimonials, benchmarks against competitors or press: none may be invented.

## Product Principles

1. Private by construction: nothing leaves the Mac, and the interface may say so only because it is true.
2. Never in the way: no focus stolen, no wait staged, nothing to dismiss before typing on.
3. Nothing said is lost: every dictation is recoverable (history, Undo, Copy).
4. Truthful states: what the interface shows (the microphone in use, the words written, the seconds taken) is measured, not decorative.

## Accessibility & Inclusion

Respect Reduce Motion (only fades remain) and VoiceOver labels on every control. Readable on light and dark content beneath it.
