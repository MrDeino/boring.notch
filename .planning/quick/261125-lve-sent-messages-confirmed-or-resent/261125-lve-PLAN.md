---
quick_id: 261125-lve
type: quick
---

# Quick 261125-lve: sent messages are confirmed, re-sent once, or shown failed

Goal: messages sent from Clive's chat never silently go missing, and no greyed-out pending row lingers once its message has arrived (or after a /clear).

## Task 1: matching, re-send and clear (pure, OrchestratorTranscript.swift)
- `chatLineMatches`: whitespace-insensitive; a `[Pasted text #N …]` / `[Image #N]` / `[image: …]` / `[file: …]` placeholder stands for any run of the sent text.
- `reconcilePending`: a block can carry several mid-turn messages, one per line, each line claimed once. A sent row still missing `staleAfter` (30 s) after the later of send and turn end is queued once more (`resent`); missing again it fails. Slash commands are dropped as before (can't be confirmed, never re-run).
- `pendingAfterClear`: on a conversation change drop sent rows up to the latest sent /clear (all sent rows if the clear came from the terminal); queued and failed rows stay.

## Task 2: store wiring (OrchestratorChat.swift)
- A 2 s Task + Task.sleep loop runs while rows are pending and reconciles (not only on ingest).
- Before a row is re-sent or failed, a fresh full blocks fetch is ingested and reconciled again; no fetch, no change.
- Clear detected in `ingestFull` (snapshot's last block gone) and `ingestBlocks(reset:)`.
- Pending bubbles in the expanded chat cap at 2 lines (`bubbleLines`).

## Verify
swiftc harness prints OK with new `Tests/QuickLveTests.swift`; Debug xcodebuild succeeds.
