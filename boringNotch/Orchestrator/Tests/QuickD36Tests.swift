import Foundation

// Quick d36: a message Claude Code took mid-turn is never re-sent. Synthetic text only.
func runQuickD36Tests() {
    let now = Date(timeIntervalSince1970: 4_000_000)
    func u(_ id: String, _ t: String) -> ChatBlock { ChatBlock(pendingID: id, text: t) }
    func pr(_ id: String, _ t: String) -> ChatBlock { ChatBlock(pendingID: id, text: t, kind: .prose) }
    func sent(_ t: String, ago: TimeInterval = 40, after: String? = nil) -> PendingMessage {
        PendingMessage(id: 1, text: t, state: .sent, sentAt: now.addingTimeInterval(-ago), after: after)
    }
    let msg = "- item 42: tidy the README headings and links."

    // Delivered mid-turn, wrapped by Claude Code: confirmed, the row goes.
    let wrapped = "<system-reminder>\nThe user sent a new message while you were working:\n\(msg)\n\nIMPORTANT: After completing your current task, you MUST address the user's message above. Do not ignore it.\n</system-reminder>"
    var r = reconcilePending([sent(msg)], blocks: [u("b1", wrapped)], known: [], now: now, idleSince: now.addingTimeInterval(-5))
    precondition(r.pending.isEmpty)
    precondition(chatLineMatches(sent: "lets do this one", line: "The user sent a new message while you were working:\nlets do this one"))

    // Markdown-leading message recorded or rendered without its marker, or as typed: both match.
    precondition(chatLineMatches(sent: msg, line: "item 42: tidy the README headings and links."))
    precondition(chatLineMatches(sent: msg, line: msg))
    precondition(chatLineMatches(sent: "* ok", line: "ok") && !chatLineMatches(sent: "ok", line: "not ok"))

    // Sent while Claude was working (the turn ended after the send) and absent from the blocks: Claude Code may hold
    // it as queued input that serve doesn't show, so it is never re-sent; Not sent + Retry instead.
    r = reconcilePending([sent("lets do this one", ago: 120)], blocks: [], known: [], now: now, idleSince: now.addingTimeInterval(-40))
    precondition(r.pending.count == 1 && r.pending[0].state == .failed && !r.pending[0].resent)
    // Turn still live on one reconcile, idle later: remembered on the row.
    var rows = reconcilePending([sent("lets do this one", ago: 10)], blocks: [], known: [], now: now, idleSince: nil).pending
    precondition(rows[0].turnSeen && rows[0].state == .sent)
    rows = reconcilePending(rows, blocks: [], known: [], now: now.addingTimeInterval(60), idleSince: .distantPast).pending
    precondition(rows[0].state == .failed)

    // Mentioned anywhere after it was sent (Claude quoting it, a tool target): may have arrived, so not re-sent.
    let blocks = [pr("p0", "earlier reply"), pr("p1", "Working on: item 42: tidy the README headings and links.")]
    r = reconcilePending([sent(msg, after: "p0")], blocks: blocks, known: [], now: now)
    precondition(r.pending[0].state == .failed)
    precondition(transcriptMentions(msg, blocks: blocks, after: "p0") && !transcriptMentions(msg, blocks: blocks, after: "p1"))
    precondition(transcriptMentions(msg, blocks: blocks, after: "gone")) // unknown anchor: whole transcript

    // Certain it never arrived (idle the whole time since the send, absent everywhere since): re-sent once, then failed.
    r = reconcilePending([sent("lets do this one", after: "p1")], blocks: blocks, known: [], now: now)
    precondition(r.pending[0].state == .queued && r.pending[0].resent)
    var again = r.pending[0]; again.state = .sent; again.sentAt = now.addingTimeInterval(-40)
    precondition(reconcilePending([again], blocks: blocks, known: [], now: now).pending[0].state == .failed)
}
