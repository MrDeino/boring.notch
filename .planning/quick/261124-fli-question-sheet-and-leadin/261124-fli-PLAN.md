---
quick_id: 261124-fli
type: quick
---

# Quick 261124-fli: roomy question sheet, text before the question shown while it is pending

Goal: a long question and the text written just before it are fully readable before answering; options stay pinned.

## Tasks
1. Cause of the missing lead-in, found with a probe Claude Code session (190x50 tmux pane like the orchestrator's,
   250 ms captures): `screenBusy` (footer "esc to interrupt") counts as working in `updateLiveReply` and the end-of-turn grace.
2. Pure helpers: `questionLeadIn`, `turnTools`, `promptPreview` (+ `PromptCard.preview`).
3. Question sheet (`QuestionCard`): one scroll area (Used N tools line, lead-in, chips + "N of M", whole question, focused
   option's preview), options + footer pinned below; the chat gives way while a question is up at every level.
4. Panel growth: question sheet fit also at the expanded level (`promptSheetExpandedBase`), up to `promptCardMaxHeight`;
   back to the expanded size after the answer.
5. Tests `Tests/QuickFliTests.swift` (synthetic probe fixtures `leadin-stream-*.txt`), snapshot scenes 92-96,
   `--cardfit` expanded grow/shrink check. Debug + Release into ./build.

Not touched: composer / focus code, the activity block in the chat, serve.
