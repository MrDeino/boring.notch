import Foundation

// Quick lve: a sent message is confirmed, re-sent once, or shown failed; never a silent grey row. Synthetic text only.
func runQuickLveTests() {
    let now = Date(timeIntervalSince1970: 3_000_000)
    let idle = now.addingTimeInterval(-60)
    func u(_ id: String, _ t: String) -> ChatBlock { ChatBlock(pendingID: id, text: t) }
    func sent(_ id: Int, _ t: String, ago: TimeInterval = 5, resent: Bool = false) -> PendingMessage {
        var m = PendingMessage(id: id, text: t, state: .sent, sentAt: now.addingTimeInterval(-ago)); m.resent = resent; return m
    }

    // Delivered: the row hands over to its block at once (whitespace differences ignored).
    var r = reconcilePending([sent(1, "please run  the tests")], blocks: [u("b1", "please run\nthe tests ")], known: [], now: now, idleSince: idle)
    precondition(r.pending.isEmpty && r.known == ["b1"])

    // Pasted-text placeholder standing in for the long middle of what was typed.
    let long = "here is the log: " + String(repeating: "line of output ", count: 60) + "what broke?"
    r = reconcilePending([sent(1, long)], blocks: [u("b1", "here is the log: [Pasted text #1 +60 lines] what broke?")], known: [], now: now, idleSince: idle)
    precondition(r.pending.isEmpty)
    r = reconcilePending([sent(1, long)], blocks: [u("b1", "[Pasted text #2 +12 lines]")], known: [], now: now, idleSince: idle)
    precondition(r.pending.isEmpty)
    precondition(!chatLineMatches(sent: long, line: "something else [Pasted text #1 +60 lines]"))
    precondition(chatLineMatches(sent: "look [image: /tmp/a.png]", line: "look [Image #1]"))

    // Two messages queued mid-turn recorded as one block, one per line: both rows clear.
    r = reconcilePending([sent(1, "first"), sent(2, "second")], blocks: [u("b1", "first\nsecond")], known: [], now: now, idleSince: idle)
    precondition(r.pending.isEmpty && r.known == ["b1"])

    // After a /clear: sent rows up to our /clear go; rows sent after it, queued and failed rows stay.
    let rows = [sent(1, "old question"), sent(2, "/clear"), sent(3, "new question"),
                PendingMessage(id: 4, text: "next", state: .queued, sentAt: nil), PendingMessage(id: 5, text: "x", state: .failed, sentAt: nil)]
    precondition(pendingAfterClear(rows).map(\.id) == [3, 4, 5])
    precondition(pendingAfterClear([sent(1, "a"), PendingMessage(id: 2, text: "b", state: .queued, sentAt: nil)]).map(\.id) == [2]) // cleared from the terminal
    // A /clear row itself never sits grey: it can't echo, so it goes once stale (never re-sent).
    precondition(reconcilePending([sent(1, "/clear", ago: 40)], blocks: [], known: [], now: now, idleSince: idle).pending.isEmpty)

    // Not delivered -> one auto re-send -> failed.
    r = reconcilePending([sent(1, "lost one", ago: 40)], blocks: [], known: [], now: now, idleSince: idle)
    precondition(r.pending.count == 1 && r.pending[0].state == .queued && r.pending[0].resent)
    precondition(reconcilePending([sent(1, "lost one", ago: 10)], blocks: [], known: [], now: now, idleSince: idle).pending[0].state == .sent) // not yet due
    precondition(reconcilePending([sent(1, "lost one", ago: 40)], blocks: [], known: [], now: now, idleSince: nil).pending[0].state == .sent) // turn live: wait
    r = reconcilePending([sent(1, "lost one", ago: 40, resent: true)], blocks: [], known: [], now: now, idleSince: idle)
    precondition(r.pending.count == 1 && r.pending[0].state == .failed)

    // No double send: once the block is there, a due row is confirmed, never queued again (nor failed).
    r = reconcilePending([sent(1, "late one", ago: 40)], blocks: [u("b1", "late one")], known: [], now: now, idleSince: idle)
    precondition(r.pending.isEmpty)
    r = reconcilePending([sent(1, "late one", ago: 40, resent: true)], blocks: [u("b1", "late one")], known: [], now: now, idleSince: idle)
    precondition(r.pending.isEmpty)
    // An older identical block (known) doesn't confirm it, so the new message isn't lost either; with no anchor
    // that block still counts as doubt (quick d36), so it shows Not sent rather than going out again.
    r = reconcilePending([sent(1, "ok", ago: 40)], blocks: [u("b0", "ok")], known: ["b0"], now: now, idleSince: idle)
    precondition(r.pending[0].state == .failed)
}
