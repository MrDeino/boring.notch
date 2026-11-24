import Foundation

// Quick fli follow-up: the multi-question review step of Claude Code 2.1.331 (no "Ready to submit" line, no Esc footer)
// is a card. Fixture multiq-review-2 is synthetic, modelled on a probe session; -check is the same with a ✓ Submit chip.
func runQuickReviewTests() {
    for name in ["multiq-review-2", "multiq-review-2-check"] {
        guard let c = detectPromptCard(screen: fixture(name)) else { preconditionFailure("\(name): review step not recognised") }
        precondition(c.kind == .question && c.review, name)
        precondition(c.items.map(\.label) == ["Submit answers", "Cancel"] && c.highlighted == 1, name)
        precondition(c.tabs.map(\.label) == ["Fruit", "Color", "Submit"] && c.tabs.prefix(2).allSatisfy(\.done), name)
        precondition(c.currentTab == 2 && c.progress == nil, name)
        precondition(c.reviewAnswers == [ReviewAnswer(question: "Which fruit do you want?", answer: "apple"),
                                         ReviewAnswer(question: "Which color do you want?", answer: "red")], name)
        precondition(c.body?.contains("→ red") == true, name) // nothing dropped now that the last line is an answer
        precondition(detectPrompt(screen: fixture(name)).count == 2, name)
        // From review: back to a question chip is BTab; Submit (1) hides the card, the prompt is over.
        precondition(tabKeys(from: 2, to: 0, review: true) == ["BTab", "BTab"] && tabKeys(from: 2, to: 1, review: true) == ["BTab"])
        precondition(hidesOnAnswer(c, keys: ["1"]))
    }
    // The older layout (with "Ready to submit your answers?") still parses, and its answers too.
    let old = detectPromptCard(screen: fixture("multiq3-review"))!
    precondition(old.review && old.reviewAnswers.map(\.answer) == ["apple", "red", "small"])
    precondition(old.body?.contains("Ready to submit") == false)
    // From the last question the Submit chip is one Tab away, and answering a question of several keeps the card up
    // (so it turns into the review card when the screen moves on).
    let q2 = detectPromptCard(screen: fixture("multiq3-3"))!
    precondition(!q2.review && tabKeys(from: q2.currentTab!, to: q2.tabs.count - 1, review: false) == ["Tab"])
    precondition(!hidesOnAnswer(q2, keys: ["1"]))
    // A numbered list in a reply with a "Review your answers" line far above is no dialog.
    precondition(detectPromptCard(screen: "Review your answers\n" + String(repeating: "text\n", count: 20) + "1. one\n2. two\n") == nil)
    // Wrapped question / answer lines join.
    precondition(reviewAnswers(["● A long question", "that wraps", "→ an answer", "on two lines"]) == [ReviewAnswer(question: "A long question that wraps", answer: "an answer on two lines")])
}
