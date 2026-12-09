---
quick_id: 261124-frv
type: quick
---

# Quick 261124-frv: the multi-question review step shows as a card

1. Probe (Claude Code 2.1.331, 190x50 pane): the review step after the last of several questions has no "Ready to submit your
   answers?" line and no "Esc to cancel" footer, so `scanPrompt` found no dialog. Accept the "Review your answers" heading
   (within 12 lines above the options) as the marker; ✓ as a chip glyph; drop the "Ready" line only when present.
2. `PromptCard.reviewAnswers` (question → answer) and a review list in the question sheet; Submit answers / Cancel stay the
   pinned option rows (1/2, arrows, Enter as for any question).
3. Tests `Tests/QuickReviewTests.swift` (synthetic fixtures `multiq-review-2*.txt`), snapshot scenes 97/98; builds into ./build.
