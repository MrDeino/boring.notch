---
quick_id: 261124-fli
status: complete
date: 2026-11-24
---

# Quick 261124-fli: question sheet, lead-in shown before answering

## Why the text before a question was missing (evidence)
- Probe session (Claude Code 2.1.330, 190x50 pane, captures every 250 ms): while the prose before a question streams, Claude Code
  hides the spinner line on the frames it draws text (frames 010-014 of the probe: no spinner, footer still "· esc to interrupt").
- Clive (and serve's `live`) read "working" off the spinner only. A spinnerless stretch with the input box up made `liveEndDue`
  true; after 3 s the live row was dropped and its paragraphs added to `liveIgnored`, so they never came back while the card was up.
  A multi-paragraph lead-in from a slower model streams for longer than 3 s.
- Once a dialog taller than the pane is up, Claude Code clips everything above it and tmux has no scrollback (history_size 0), and
  the JSONL has no assistant line until the answer: the live row is the only copy, so it must survive.
- Fix: `screenBusy` (the footer says "esc to interrupt") counts as working for the live row and the grace re-check.

## Changes
- Question sheet: the chat gives way while a question is up (open and expanded). One scroll area holds "Used N tools" (tap to
  open the calls), the turn's text before the question (transcript prose + live row, else the screen lead-in), the chip row with
  "N of M", the whole question (13 pt, max 620 pt line), and the focused option's preview box (parsed from the screen). Options,
  "Something else…", "Chat about this" and esc stay pinned below; options take their height first and scroll, the reading area
  keeps at least 40% of the notch. Nothing is clamped: no line limits, everything scrolls.
- Multi-question prompts stay one at a time (the existing chip/Tab flow, answers sent as before); a later step scrolls to its question.
- The notch grows for the sheet at the open level (as before, now to the full natural height) and at the expanded level, up to
  screen height - 80; it returns after the answer. Permission cards unchanged.
- Known limit: a question taller than the 50-row pane is clipped by Claude Code itself ("↑ N more lines"); its hidden head is not
  on the screen, so it can't be shown.

## Checks
- swiftc unit harness OK (QuickFliTests: cause reproduced and fixed on the probe sequence, lead-in, tools, preview).
- run.sh OK (scenes 92-96 viewed: long lead-in + brief open/expanded, multi-question 2 of 3, preview box, screen lead-in);
  --cardfit OK (with ORCH_BASE on a dead port: without it the harness pulls the live chat's blocks), new expanded grow/shrink check;
  --qlevel OK.
- Debug and Release (ENABLE_HARDENED_RUNTIME=NO, ORCH_NO_SPARKLE) BUILD SUCCEEDED into ./build/dd-Debug and ./build/dd-Release.
