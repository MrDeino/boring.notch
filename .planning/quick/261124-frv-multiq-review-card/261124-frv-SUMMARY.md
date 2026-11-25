---
quick_id: 261124-frv
status: complete
date: 2026-11-24
---

# Quick 261124-frv: multi-question review card

## Cause (probe session, Claude Code 2.1.331)
The review step now reads: chip row, "Review your answers", "● question / → answer" pairs, "❯ 1. Submit answers / 2. Cancel",
and nothing below: the "Ready to submit your answers?" line and the "Enter to select … Esc to cancel" footer are gone. `scanPrompt`
needed one of the two, so no card appeared once the last question was answered (the card stays up for that answer by design, then
the prompt went nil). Tab/BTab between the chips and the review step work in the probe as `tabKeys` sends them.

## Changes
- Parser: "Review your answers" above the options marks the dialog; ✓ accepted as a chip glyph; review body keeps its last answer;
  `reviewAnswers` parsed (wrapped lines joined).
- Question sheet: on the review step, the reading area shows "Review your answers" and one row per question with its answer;
  Submit answers (primary, 1) and Cancel (2) are the pinned rows; esc and the chips (BTab back to a question) as before.
- Known limit (unchanged): with every chip answered (☒), a chip row can't tell which question is on screen, so a chip tap from a
  revisited earlier question counts Tabs from the last one.

## Checks
Unit harness OK (QuickReviewTests + existing review tests); run.sh OK, scenes 97/98 viewed; --cardfit / --qlevel OK (offline);
Debug and Release (ENABLE_HARDENED_RUNTIME=NO) BUILD SUCCEEDED into ./build.
