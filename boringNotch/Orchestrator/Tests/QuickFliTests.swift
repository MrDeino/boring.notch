import Foundation

// Quick fli: the text before a question survives until the question is answered, and the question sheet's pure parts.
// Fixtures leadin-stream-*.txt: a synthetic probe turn (Claude Code 2.1.330, 190x50 pane): prose streaming with the spinner
// shown (1), hidden while the text is drawn (2), shown again (3), then a dialog taller than the pane (dialog) that clips the prose.
func runQuickFliTests() {
    let s1 = fixture("leadin-stream-1"), s2 = fixture("leadin-stream-2"), s3 = fixture("leadin-stream-3")
    let dlg = fixture("leadin-stream-dialog")

    // The cause: frame 2 has no spinner, so spinner-only `working` is false with the input box up -> the 3 s grace ran.
    precondition(parseLiveStatus(screen: s2) == nil)
    precondition(liveEndDue(working: false, hasRow: true, cardUp: false, screen: s2))
    // The footer still says the turn runs; idle and dialog screens don't.
    precondition(screenBusy(s1) && screenBusy(s2) && screenBusy(s3))
    precondition(!screenBusy(dlg) && !screenBusy(fixture("inputbox")))
    precondition(!liveEndDue(working: parseLiveStatus(screen: s2) != nil || screenBusy(s2), hasRow: true, cardUp: false, screen: s2))

    // The dialog clips everything above it: the screen alone has no lead-in, the card still parses.
    precondition(screenLeadIn(screen: dlg) == nil)
    precondition(detectPromptCard(screen: dlg)?.kind == .question)

    // Replay like the manager: working = spinner || footer; a long spinnerless stretch (frame 2 for > 3 s) must not drop the row.
    var live: String?, ignored = Set<String>()
    for s in [s1, s2, s2, s2, s2, s3, dlg, dlg] {
        let working = parseLiveStatus(screen: s) != nil || screenBusy(s)
        let card = detectPromptCard(screen: s) != nil
        live = nextLiveReply(previous: live, screen: s, blocks: [], working: working, cardUp: card, ignore: ignored)
        if liveEndDue(working: working, hasRow: live != nil, cardUp: card, screen: s), let r = live { ignored.formUnion(liveKeys(r)); live = nil }
    }
    guard let held = live else { preconditionFailure("lead-in dropped before the question") }
    precondition(held.hasPrefix("KITCHEN-ONE") && held.contains("KITCHEN-THREE") && held.components(separatedBy: "\n\n").count == 3)
    // Before the fix (spinner only) the same replay loses the text that streamed before the grace ran out.
    var old: String?, oldIgnored = Set<String>()
    for s in [s1, s2, s2, s2, s2, s3, dlg, dlg] {
        let working = parseLiveStatus(screen: s) != nil
        let card = detectPromptCard(screen: s) != nil
        old = nextLiveReply(previous: old, screen: s, blocks: [], working: working, cardUp: card, ignore: oldIgnored)
        // the grace elapsed during the 4 spinnerless frames (2 s at serve's 500 ms tick, more for a slower model)
        if s == s2, liveEndDue(working: working, hasRow: old != nil, cardUp: card, screen: s), let r = old { oldIgnored.formUnion(liveKeys(r)); old = nil }
    }
    precondition(old?.contains("KITCHEN-ONE") != true) // the head of the reply is gone (what streamed after the drop may come back)

    // The sheet's lead-in: the turn's transcript prose, then the live row (else the screen above the dialog).
    func blk(_ json: String) -> ChatBlock { try! JSONDecoder().decode(ChatBlock.self, from: Data(json.utf8)) }
    let turn = [blk(#"{"id":"u0","kind":"prose","text":"Earlier turn."}"#), blk(#"{"id":"u1","kind":"user","text":"plan it"}"#),
                blk(#"{"id":"t1","kind":"tool","name":"Read","target":"plan.md","result":"40 lines"}"#),
                blk(#"{"id":"p1","kind":"prose","text":"I read the plan."}"#),
                blk(#"{"id":"t2","kind":"tool","name":"Bash","target":"ls","result":"ok"}"#),
                blk(#"{"id":"q1","kind":"tool","name":"AskUserQuestion","target":"Approve?"}"#)]
    precondition(questionLeadIn(blocks: turn, live: held, screen: dlg) == "I read the plan.\n\n" + held)
    precondition(questionLeadIn(blocks: turn, live: nil, screen: dlg) == "I read the plan.")
    precondition(questionLeadIn(blocks: [], live: nil, screen: dlg) == nil)
    // No live row: the prose right above a short dialog is read off the screen.
    let lead1q = questionLeadIn(blocks: [], live: nil, screen: fixture("leadin-1q"))
    precondition(lead1q?.contains("SINGLE-LEADIN-END") == true)
    precondition(turnTools(turn).map(\.id) == ["t1", "t2"])
    precondition(turnTools([]).isEmpty)

    // Preview questions: the focused option's box, its inner lines with indentation kept.
    let pv = detectPromptCard(screen: fixture("question-preview"))
    precondition(pv?.items.map(\.label) == ["Stacked", "Side by side", "Compact"])
    let box = pv?.preview?.components(separatedBy: "\n") ?? []
    precondition(box.first == "+----------------------------+" && box.contains("|  Card title                |"))
    precondition(box.last == "+----------------------------+")
    precondition(detectPromptCard(screen: fixture("leadin-1q"))?.preview == nil)
}
