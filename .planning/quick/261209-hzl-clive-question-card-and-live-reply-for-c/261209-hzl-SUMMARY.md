---
phase: quick-261209-hzl
plan: 01
subsystem: orchestrator
tags: [clive, prompt-card, live-reply, claude-code-2.1.340]
key-files:
  created:
    - boringNotch/Orchestrator/Tests/QuickHzlTests.swift
    - boringNotch/Orchestrator/Tests/fixtures/c340-*.txt (11)
  modified:
    - boringNotch/Orchestrator/OrchestratorPromptParse.swift
    - boringNotch/Orchestrator/OrchestratorPromptCard.swift
    - boringNotch/Orchestrator/OrchestratorManager.swift
    - boringNotch/Orchestrator/OrchestratorTranscript.swift
    - boringNotch/Orchestrator/OrchestratorModels.swift
completed: 2026-12-09
---

# Quick 261209-hzl: Clive question card and live reply for Claude Code 2.1.340

The question card is now built from serve's `questions`; the screen only gives the cursor, ticks and which question is up. The live row follows serve's `live` flag and no longer shows quote bars or table drawing.

**Read first:** serve's `live` is false while reply text is streaming (see Open issue). It needs a fix on the serve side.

## Commits

- `966f475` fixtures from real 2.1.340 screens, decode `approval.questions`
- `0092e54` question card from serve's questions, 2.1.340 keys
- `b5d278a` live reply on serve's `live`, drawing stripped, row drops when the reply lands

## What changed

- `detectPromptCard(screen:questions:)`: header, text, options, descriptions, multi-select and the "Type something else" row come from `approval.questions`, else the unanswered AskUserQuestion block (`pendingQuestions`). An approval event that lands after its screen rebuilds the card.
- A dialog is now "numbered options and no input box". The countdown line is ignored.
- Without questions, any dialog is read as a permission card.
- Submit step shows the screen's "Header: answer" lines under "Your answers".
- Removed: the "Chat about this" row and button, footer and review-heading scraping, `reviewAnswers`, screen-description parsing, `screenBusy`.
- Live row: box-drawn lines skipped, `▎` stripped, row dropped once the turn is not live and the transcript ends in prose.

## Results

- Unit harness: compiled and printed `OK` (exit 0) on the final commit.
- Release build (ad-hoc, `ORCH_NO_SPARKLE`): `** BUILD SUCCEEDED **`.
- Snapshot harness: compiles (exit 0). Not run.

## Probe observations (2.1.340, 190x50)

- Options are still numbered with `❯` on the cursor row. The only state with no `❯ N.` row is the cursor on a multi-select's Next/Submit row.
- Single-select: a digit answers. On the free-text row a digit moves the cursor there; text + Enter answers.
- Multi-select: a digit ticks and does not move the cursor, on the free-text row too. Next/Submit ignores Tab; Enter confirms. With one question, Tab only moves to Submit.
- Tab/BTab move between questions from an option row. Up, Up, Tab from the Next row works.
- Submit step: `1. Submit answers` / `2. Cancel`.
- Countdown: one line under the footer; any key removes it. Captured with `askUserQuestionTimeout: 60s` passed to the throwaway session only.
- `esc to interrupt` still appeared in the footer while streaming (manual permission mode), unlike the brief. The code no longer relies on it.
- **The spinner line is missing while text streams.**

## Open issue (serve side)

serve's `chatLive` reads the spinner line, so `live` is false while a reply is being written. Per the plan, no screen scraping was added back here. As a stopgap, growing text restarts the 3 s end-of-turn grace. Still possible until serve is fixed:

- the row never starts if no poll caught the spinner;
- a pause of more than 3 s mid-reply drops the row;
- Clive may show idle while text is streaming.

## Deviations from plan

1. **[Rule 1] Next/Submit, chip and free-text keys** (`nextKeys`, `chipKeys`, `freeTextKeys`). The old keys (Tab for Submit, digit to focus free text) do not work on 2.1.340 multi-select. `hidesOnAnswer` now looks at the last key.
2. **[Rule 1] Grace restarts while the row's text changes** (see Open issue).
3. **Submit step** is detected by its two options being exactly "Submit answers"/"Cancel", not "no question matched", so a permission dialog with stale questions is not misread.
4. **Deleted** `QuickChromeTests.swift`, `fixtures/review-chrome.txt` and snapshot scene 20b: they tested removed parsing on a layout that has an input box under the dialog.
5. **`esc to interrupt` text remains** in `OrchestratorPure.swift` (optional old-format match), `OrchestratorTranscript.swift` (exclusion filter) and `OrchestratorChat.swift` (Clive's own hint label). None is a dependency, but the plan's "grep returns nothing" check does not pass for that string.
6. **TDD:** no separate RED commits; tests were committed with the code.

## Not verified

- Nothing was run in the app (not installed or launched); card layout and taps are untested on screen.
- Option previews on 2.1.340 (the probe model sent none); the older preview fixture still passes.
- Permission dialogs other than Bash; narrow panes where the footer wraps.
- Snapshot harness checks that expect a question card (`--qlevel`, `--cardfit`, `--keymock`, `--slowmock`, ask scenes): their fixtures and mocks send no `questions`, so they now get permission-style cards and would likely fail.
- The throwaway sessions left folder-trust entries and transcripts for temporary `/tmp/hzl.*` directories in the user's Claude Code data. The directories and the `hzl` tmux server are gone; the `orchestrator` session was not touched.

## Hand check (one real question dialog)

1. Ask the orchestrator something that makes Claude call AskUserQuestion with 2 questions, the second multi-select.
2. The card shows the header, "1 of 2", options with descriptions and the "Something else…" field.
3. Pick on question 1: the card moves to question 2.
4. Tick two boxes: ticks match the terminal. Type in "Something else…" and press Enter: the terminal's free-text row fills.
5. Press Submit: the "Your answers" step appears. Submit answers; the card closes.
6. Leave a question open until "auto-continue in Ns" shows: the card does not flicker.
7. Ask for a long reply with a quote and a table: no `▎` or grid lines in the live row, and the row is replaced by the transcript block. Watch whether it drops early (Open issue).

Keyboard Up/Down on the card moves Clive's own highlight, not the terminal's cursor (unchanged behaviour).

## Self-Check: PASSED

Commits `966f475`, `0092e54`, `b5d278a` and the created files exist.
