---
quick_id: 261124-e8r
status: complete
date: 2026-11-24
---

# Quick 261124-e8r: terminal-style tool activity, questions always appear

## Question root cause (evidence)
- Probe session (Claude Code 2.1.330, 76x30 pane like the orchestrator's): while an AskUserQuestion dialog is up, the JSONL has no
  assistant/tool_use line; it is written after the answer. So /api/chat/blocks and SSE `blocks` never carry a pending question;
  the card can only come from the screen.
- A question whose options carry `preview` draws the preview box beside the options and on below the last one; the last option sat
  17 non-blank lines above the "Esc to cancel" footer. `scanPrompt` needed it within 4 -> `detectPromptCard` nil -> no card
  (old code: options [] on the fixture). The orchestrator's real questions used `preview` on 2026-11-22 and 2026-11-23.
- Ruled out: decoding (unknown option fields are ignored, test added), tall briefs (clamped to the pane with "↑ N more lines",
  still parse), de-dup and the blocks path (no pending block exists to drop).

## Changes
- PromptParse: preview column cut off option labels; with a preview column the footer may be further down (no ❯ input line in
  between); no option details from box lines.
- Transcript (pure): `chatItems` (consecutive tool calls grouped, AskUserQuestion never folded), `activityHeading`,
  `activityLine`, `activitySummary`; prose drops ``` fences (code shows monospace) and shows `#` headings bold.
- Chat: a live tool run is one fixed-height block (pulsing dot + shimmering present-tense heading, newest 3 calls); otherwise one
  quiet summary line ("Read 2 files, ran 1 command · 1 failed") that taps open to the full rows. Text stays in order around it.
- Snapshots 88-91; fixtures question-preview.txt / question-tall.txt (synthetic probe); Tests/QuickE8rTests.swift.

## Checks
swiftc harness OK; Debug and Release (ENABLE_HARDENED_RUNTIME=NO) BUILD SUCCEEDED into ./build/dd-Debug and ./build/dd-Release.
Composer text field / focus code untouched. Preview questions show no Other: Claude Code offers none on that dialog (notes only).
