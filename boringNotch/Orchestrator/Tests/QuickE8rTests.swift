import Foundation

// Quick e8r: questions with option previews reach the card; tool calls grouped like the terminal.
func runQuickE8rTests() {
    // Preview layout (synthetic probe, Claude Code 2.1.330): the box sits right of the options and runs ~17 lines below the last one.
    let pv = fixture("question-preview")
    precondition(detectPrompt(screen: pv).map(\.label) == ["Stacked", "Side by side", "Compact"])
    let pc = detectPromptCard(screen: pv)!
    precondition(pc.kind == .question && pc.question == "Which layout for the card?" && pc.header == "Layout")
    precondition(pc.items.allSatisfy { $0.detail == nil }) // box lines are not descriptions
    // Same layout with the input box (❯ line) between the options and the footer is not a live dialog.
    precondition(detectPrompt(screen: pv.replacingOccurrences(of: "  Chat about this", with: "❯ draft")).isEmpty)
    // A plain question still needs its last option near the footer.
    precondition(detectPrompt(screen: "❯ 1. Yes\n  2. No\n" + String(repeating: "x\n", count: 6) + "Esc to cancel\n").isEmpty)
    // Tall question (45-line brief) clamped to the pane with "↑ N more lines": still a card with all five options.
    let tall = detectPromptCard(screen: fixture("question-tall"))!
    precondition(tall.kind == .question && tall.items.map(\.label) == ["Dispatch", "Edit brief", "Cancel", "Type something.", "Chat about this"])
    precondition(tall.items[3].role == .freeText && tall.items[0].detail == "start the run now")

    func blk(_ j: String) -> ChatBlock { try! JSONDecoder().decode(ChatBlock.self, from: Data(j.utf8)) }
    let u = blk(#"{"id":"u","kind":"user","text":"go"}"#)
    let r1 = blk(#"{"id":"t1","kind":"tool","name":"Read","target":"/a/b/orch.js","result":"x (+119 lines)"}"#)
    let b1 = blk(#"{"id":"t2","kind":"tool","name":"Bash","target":"node orch.js runs","result":null}"#)
    let q = blk(#"{"id":"q","kind":"tool","name":"AskUserQuestion","target":"Ship?","questions":[{"question":"Ship?","options":[{"label":"Yes","preview":"x"}],"multiSelect":false}],"answers":null}"#)
    let p = blk(#"{"id":"p","kind":"prose","text":"Done."}"#)
    let e = blk(#"{"id":"t3","kind":"tool","name":"Grep","target":"foo","result":"error: bad"}"#)

    // Text in order with the tool runs between it; a question is never folded into a run.
    let items = chatItems([u, r1, b1, q, e, p])
    precondition(items.map(\.id) == ["u", "tools-t1", "q", "tools-t3", "p"])
    precondition(items[1] == .tools([r1, b1]) && items[2] == .block(q))
    precondition(q.questions?.first?.options?.first?.label == "Yes") // unknown option fields (preview) don't break decoding
    precondition(chatItems([]).isEmpty && chatItems([p]) == [.block(p)])
    // The run's id is its first call, so it stays put while calls are added.
    precondition(chatItems([u, r1]).last?.id == chatItems([u, r1, b1]).last?.id)

    // Heading follows the newest call; "Thinking…" once it is back.
    precondition(activityHeading([r1, b1]) == "Running node orch.js runs…")
    precondition(activityHeading([r1]) == "Thinking…")
    precondition(activityHeading([blk(#"{"id":"x","kind":"tool","name":"Read","target":"/p/q/Chat.swift"}"#)]) == "Reading Chat.swift…")
    precondition(activityHeading([blk(#"{"id":"x","kind":"tool","name":"Grep","target":"askRow"}"#)]) == "Searching for askRow…")
    precondition(activityHeading([blk(#"{"id":"x","kind":"tool","name":"Bash","target":"git log (+2 lines)"}"#)]) == "Running git log…")
    precondition(activityHeading([blk(#"{"id":"x","kind":"tool","name":"mcp__graft__find_code"}"#)]) == "Calling code…")
    precondition(activityHeading([b1], waiting: true) == "Waiting for your answer…")

    precondition(activityLine(r1) == ("Read(orch.js)", "120 lines"))
    precondition(activityLine(b1) == ("Bash(node orch.js runs)", nil))
    precondition(activityLine(blk(#"{"id":"x","kind":"tool","name":"Edit","target":"/a/f.swift","result":"ok","added":3,"removed":1}"#)).result == "+3 −1")

    precondition(activitySummary([r1, b1, r1, e]) == "Read 2 files, ran 1 command, searched 1 pattern · 1 failed")
    precondition(activitySummary([blk(#"{"id":"x","kind":"tool","name":"TodoWrite","result":"ok"}"#)]) == "Used 1 tool")
    precondition(activitySummary([b1, blk(#"{"id":"x","kind":"tool","name":"Skill","result":"ok"}"#)]) == "Ran 1 command, used 1 other tool")

    // Prose: fenced code drops its fences and is code; # headings are bold; plain text stays as it was.
    let a = proseAttributed("Intro\n```swift\nlet x = *1*\n```\n## Next\nend")
    precondition(String(a.characters) == "Intro\nlet x = *1*\nNext\nend")
    let codeRun = a.runs.first { String(a[$0.range].characters) == "let x = *1*" }
    precondition(codeRun?.inlinePresentationIntent == .code)
    precondition(a.runs.contains { String(a[$0.range].characters) == "Next" && $0.inlinePresentationIntent == .stronglyEmphasized })
    precondition(String(proseAttributed("#1 is fixed\n- a\n- b").characters) == "#1 is fixed\n- a\n- b")
}
