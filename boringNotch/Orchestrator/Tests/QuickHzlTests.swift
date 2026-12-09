import Foundation

// Claude Code 2.1.340, real captures (c340-*.txt, 190x50, capture-pane -p -J, placeholder prompts). Observed:
//  - Options are still numbered "N. label" with ❯ on the cursor row. One question: "Ask · Header" above it; several:
//    "Ask  Fruit ✔   Sizes   Submit" (✔ after an answered header; the current chip is colour only).
//  - Single-select: a digit answers (and moves to the next question). The free-text row "Type something else": its
//    digit moves the ❯ onto it, text + Enter answers.
//  - Multi-select: a digit ticks, the ❯ stays (also on the free-text row, so arrows are needed to type there; text +
//    Enter fills it and drops the ❯ to Next/Submit). The unnumbered Next/Submit row ignores Tab; Enter confirms.
//    Elsewhere Tab/BTab move between questions; with only one question Tab just moves the ❯ onto Submit.
//  - Submit step: "Header:  answer" lines, then "1. Submit answers" / "2. Cancel".
//  - The countdown (askUserQuestionTimeout) is one line under the footer; any key removes it.
//  - The spinner line is on screen only until text starts to stream: streaming frames (c340-stream) have none.

/// A question as serve sends it. Options are labels, or "label|description".
func askQ(_ header: String, _ question: String, _ options: [String], multi: Bool = false) -> AskQuestion {
    let o = options.map { s -> [String: Any] in
        let p = s.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return ["label": p[0], "description": p.count > 1 ? p[1] : ""]
    }
    let d: [String: Any] = ["header": header, "question": question, "multiSelect": multi, "options": o]
    return try! JSONDecoder().decode(AskQuestion.self, from: JSONSerialization.data(withJSONObject: d))
}

/// What serve would send for each of the older question fixtures.
func fixtureQuestions(_ name: String) -> [AskQuestion]? {
    let fruits = askQ("Fruit", "Which fruits do you want?", ["apple|Apple", "banana|Banana", "cherry|Cherry"], multi: true)
    let fruit = askQ("Fruit", "Which fruit do you want?", ["apple|Apple", "banana|Banana"])
    let color = askQ("Color", "Which color do you want?", ["red|Red", "blue|Blue"])
    let size = askQ("Size", "Which size do you want?", ["small|Small", "large|Large"])
    let colour = askQ("Colour", "Pick a colour", ["Red|Red", "Blue|Blue"])
    let brief = askQ("Dispatch", "Dispatch it?", ["Dispatch|start the run now", "Edit brief", "Cancel"])
    let window = askQ("Window", "How should the notch grow when the conversation is open and the expanded view needs more height than the panel allows?",
                      ["Resize the existing panel downward", "Add a second child window"])
    switch name {
    case "question": return [askQ("Fruit", "Which fruit do you like?", ["apple|Apple", "banana|Banana", "cherry|Cherry"])]
    case "multiselect-1", "multiselect-toggled", "multiq-tab2", "review-submit": return [fruits, color]
    case "multiq-back": return [fruits, color, size]
    case "multiselect-single": return [askQ("Pet", "Which pets do you want?", ["cat|Cat", "dog|Dog"], multi: true)]
    case "multiq3-1", "multiq3-2", "multiq3-3", "multiq3-review": return [fruit, color, size]
    case "multiq-review-2", "multiq-review-2-check": return [fruit, color]
    case "phase6-multiq-1", "phase6-multiq-2": return [window, askQ("Color", "Which accent colour?", ["Orange", "Blue"])]
    case "freetext-1q-before", "freetext-1q-focused": return [colour]
    case "freetext-2q-before", "freetext-2q-focused": return [colour, askQ("Size", "Pick a size", ["Small", "Large"])]
    case "leadin-1q": return [askQ("Fruit", "Which fruit do you prefer?", ["apple", "banana"])]
    case "leadin-stream-dialog": return [askQ("Plan", "Approve the plan?", ["Approve", "Revise", "Cancel"])]
    case "question-preview": return [askQ("Layout", "Which layout for the card?", ["Stacked", "Side by side", "Compact"])]
    case "question-tall": return [brief]
    default: return nil
    }
}

func fixtureCard(_ name: String) -> PromptCard? { detectPromptCard(screen: fixture(name), questions: fixtureQuestions(name)) }

func runQuickHzlTests() {
    let colour = [askQ("Colour", "Pick a colour", ["Red|A warm colour", "Blue|"])]
    func card(_ f: String, _ q: [AskQuestion]?) -> PromptCard { detectPromptCard(screen: fixture(f), questions: q)! }

    // One question: everything from serve, the cursor from the screen.
    let q1 = card("c340-q1", colour)
    precondition(q1.kind == .question && q1.header == "Colour" && q1.question == "Pick a colour" && q1.progress == nil)
    precondition(q1.items.map(\.label) == ["Red", "Blue", "Type something else"] && q1.items.map(\.number) == [1, 2, 3])
    precondition(q1.items.map(\.detail) == ["A warm colour", nil, nil] && q1.items[2].role == .freeText)
    precondition(q1.highlighted == 1 && !q1.multiSelect && q1.tabs.map(\.label) == ["Colour"])
    precondition(hidesOnAnswer(q1, keys: ["1"]))
    let down = card("c340-q1-down", colour)
    precondition(down.highlighted == 2 && promptIdentity(down) == promptIdentity(q1))
    // The countdown line is chrome.
    precondition(card("c340-countdown", colour) == q1)
    let ticking = fixture("c340-countdown").replacingOccurrences(of: "in 20s", with: "in 3s")
    precondition(detectPromptCard(screen: ticking, questions: colour) == q1)
    // Free text.
    let typing = card("c340-freetext", colour)
    precondition(freeTextFocused(typing, number: 3) && !freeTextFocused(q1, number: 3))
    precondition(freeTextKeys(q1, number: 3) == ["3"] && promptIdentity(typing) == promptIdentity(q1))

    // Two questions: single-select, then multi-select.
    let two = [askQ("Fruit", "Pick a fruit", ["apple|Crisp", "banana|Soft", "cherry|Small"]),
               askQ("Sizes", "Which sizes", ["small|S", "medium|M", "large|L"], multi: true)]
    let m1 = card("c340-multi-1", two)
    precondition(m1.currentTab == 0 && m1.progress == "1 of 2" && m1.header == "Fruit" && !m1.multiSelect)
    precondition(m1.tabs == [PromptTab(label: "Fruit", done: false), PromptTab(label: "Sizes", done: false), PromptTab(label: "Submit", done: false)])
    precondition(!hidesOnAnswer(m1, keys: ["1"]))
    let m2 = card("c340-multi-tab2", two)
    precondition(m2.currentTab == 1 && m2.header == "Sizes" && m2.multiSelect && m2.highlighted == 1)
    precondition(m2.items.map(\.checked) == [false, true, false, nil] && m2.tabs.prefix(2).allSatisfy(\.done))
    precondition(nextKeys(m2) == ["Tab"] && !hidesOnAnswer(m2, keys: nextKeys(m2)))
    precondition(freeTextKeys(m2, number: 4) == ["Down", "Down", "Down"])
    // ❯ on the Next row: no option highlighted, still the same card.
    let nx = card("c340-multi-next", two)
    precondition(nx.highlighted == nil && promptIdentity(nx) == promptIdentity(m2) && detectPrompt(screen: fixture("c340-multi-next")).count == 4)
    precondition(nextKeys(nx) == ["Enter"] && freeTextKeys(nx, number: 4) == ["Up"])
    precondition(chipKeys(nx, to: 0) == ["Up", "Up", "BTab"] && chipKeys(m2, to: 0) == ["BTab"])
    var lone = m2; lone.tabs = [PromptTab(label: "Sizes", done: false)]
    precondition(nextKeys(lone) == ["Tab", "Enter"] && hidesOnAnswer(lone, keys: nextKeys(lone)))
    for k in nextKeys(lone) + chipKeys(nx, to: 0)! + freeTextKeys(m2, number: 4) { precondition(OrchestratorPost.allowedKeys.contains(k)) }

    // Submit step.
    let sub = card("c340-submit", two)
    precondition(sub.kind == .question && sub.review && sub.currentTab == 2 && sub.header == nil && sub.progress == nil)
    precondition(sub.items.map(\.label) == ["Submit answers", "Cancel"] && sub.highlighted == 1)
    precondition(sub.body == "Fruit:  banana\nSizes:  medium")
    precondition(hidesOnAnswer(sub, keys: ["1"]))

    // Permission dialog: no questions, read off the screen.
    let p = card("c340-permission", nil)
    precondition(p.kind == .permission && p.title == "Bash command" && p.purpose == "Create empty placeholder.txt in working directory")
    precondition(p.body == "touch placeholder.txt" && p.question == "Do you want to proceed?")
    precondition(p.items.count == 4 && p.items[3].role == .deny)
    // Stale questions never turn another dialog into a question card.
    precondition(card("c340-permission", colour) == p && card("c340-permission", two) == p)

    // Input box on screen: no prompt, whatever serve says.
    for f in ["c340-stream", "c340-idle"] {
        precondition(detectPromptCard(screen: fixture(f)) == nil && detectPromptCard(screen: fixture(f), questions: colour) == nil)
        precondition(detectPrompt(screen: fixture(f)).isEmpty)
    }

    // pendingQuestions: the approval wins, else the unanswered block.
    func blk(_ j: String) -> ChatBlock { try! JSONDecoder().decode(ChatBlock.self, from: Data(j.utf8)) }
    let open = blk(#"{"id":"q","kind":"tool","name":"AskUserQuestion","questions":[{"question":"Block?","options":[]}]}"#)
    let done = blk(#"{"id":"d","kind":"tool","name":"AskUserQuestion","questions":[{"question":"Old?"}],"answers":[]}"#)
    let appr = try! JSONDecoder().decode(OrchestratorApproval.self, from: Data(
        #"{"id":"a","tool":"AskUserQuestion","questions":[7,{"header":"H","question":"Approval?","multiSelect":false,"options":[{"label":"x","description":""}]}]}"#.utf8))
    precondition(appr.questions?.map(\.question) == ["Approval?"]) // the malformed entry drops out
    precondition(pendingQuestions(approval: appr, blocks: [open])?.first?.question == "Approval?")
    precondition(pendingQuestions(approval: nil, blocks: [open, done])?.first?.question == "Block?")
    precondition(pendingQuestions(approval: nil, blocks: [done]) == nil)
    let bash = try! JSONDecoder().decode(OrchestratorApproval.self, from: Data(#"{"id":"b","tool":"Bash"}"#.utf8))
    precondition(bash.questions == nil && pendingQuestions(approval: bash, blocks: [open]) == nil)

    // Live row: quote bar and table drawing left out, the paragraphs around them kept.
    let user = blk(#"{"id":"u","kind":"user","text":"about fruit"}"#)
    let row = screenLiveReply(screen: fixture("c340-stream"), blocks: [user])!.text
    precondition(row.hasPrefix("Apples are one of the most") && row.contains("\n\nA quoted line about pears\n\n") && row.contains("Fruit has been part of human diets"))
    precondition(!row.contains("▎") && !row.unicodeScalars.contains { (0x2500...0x257F).contains($0.value) })
    precondition(!row.contains("banana"))
    // The reply is in the transcript and the turn is over: the row goes, even where it doesn't match the screen text.
    let reply = blk(#"{"id":"p","kind":"prose","text":"The final reply, worded differently."}"#)
    precondition(nextLiveReply(previous: row, screen: fixture("c340-idle"), blocks: [user, reply], working: false) == nil)
    precondition(nextLiveReply(previous: row, screen: fixture("c340-idle"), blocks: [user, reply], working: true) != nil)
    // Reply not in yet (the turn's last block is a tool): nothing is lost.
    let tool = blk(#"{"id":"t","kind":"tool","name":"Read","target":"a","result":"ok"}"#)
    precondition(nextLiveReply(previous: row, screen: fixture("c340-stream"), blocks: [user, tool], working: false) != nil)
}
