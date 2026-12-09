---
quick_id: 261125-lve
status: complete
---

# Quick 261125-lve: sent messages are confirmed, re-sent once, or shown failed

## Root causes
- **(a) confirmed.** `reconcile()` ran only inside `apply()`, so only when blocks came in. While streaming, a /clear (empty new transcript) or a message Claude Code dropped brings no blocks event, so a sent row never aged out. `ingestBlocks(running: false, [])` also returns before reconciling.
- **(b) partly confirmed.** serve unwraps `<pasted_content>`, but a placeholder (`[Pasted text #1 +N lines]`, `[Image #1]`) in the recorded text never matched the exact comparison. Also: several messages queued mid-turn are recorded as one user block, one per line, so none of them matched.
- **(c) confirmed.** `sendText` returning true only means tmux typed it. A row that never appeared was **dropped silently** after 30 s idle. That is how messages went missing with no sign.
- **(d) refuted as a hang.** `.sending` lasts only while uploads/POST run (bounded by the 20/30 s session timeouts) or while the deliberate guards hold (a prompt is up, serve unreachable, another POST running).
- The tall grey bubble came from the expanded view: user bubbles showed the full text with no line cap.

## Changes
- `chatLineMatches` tolerates whitespace and placeholders. `reconcilePending` claims a merged block line by line. A missing sent row is re-sent once (`resent`), then marked failed with Retry/Edit. Slash commands are still dropped, never re-run.
- The store reconciles every 2 s while rows are pending, using a Task + Task.sleep loop that ends when the list is empty. Before any re-send or fail it fetches the full transcript again, and if that fetch fails nothing changes. So a message that did arrive is never typed twice. A re-send still clears Claude's box first and keeps the prompt/permission guard.
- On /clear or reset, `pendingAfterClear` drops the sent rows typed into the old conversation.
- Pending bubbles in the expanded chat are capped at 2 lines, truncated.

## Checks
- swiftc harness: OK. New `Tests/QuickLveTests.swift` covers delivered, pasted-text placeholder, merged mid-turn block, after-clear, not delivered → one re-send → failed, and no double send. The qei/jlm stale assertions were updated: due rows are now re-sent instead of dropped.
- Debug xcodebuild (ad-hoc, `ENABLE_HARDENED_RUNTIME=NO`) into `./build/dd-Debug`: BUILD SUCCEEDED.

## Manual checks
1. Send a message while Claude is working. The grey row should clear when Claude takes it at turn end. If Claude drops it, it is re-sent about 30 s after the turn ends, once.
2. Run /clear, then send. The /clear row should go, and the new message should clear when it appears.
3. Paste a long message. The pending bubble should stay about 2 lines and clear when the message lands.
4. Stop serve after sending, or block the message. The row should show "Not sent" with Retry, never a grey row that stays.
5. Music controls still work (no music code touched).
