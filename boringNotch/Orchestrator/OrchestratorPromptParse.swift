import Foundation

struct PromptOption: Equatable {
    let number: Int
    let label: String
}

/// Numbered options of a Claude Code prompt on the screen, [] when none.
func detectPrompt(screen: String) -> [PromptOption] {
    scanPrompt(screen, window: 40)?.options ?? [] // same window as detectPromptCard, so they never disagree
}

/// Shared scan behind detectPrompt and detectPromptCard: trimmed non-blank lines plus where the winning
/// option run sits and which option carries the ❯ pointer. A dialog replaces the input box, so there is a
/// prompt only while that box is off screen.
// ponytail: bottom-window heuristic: the last option must be within the last 4 non-blank lines (countdown
// line not counted); retune if Claude Code adds more footer lines.
// preview: options carry `preview` (Claude Code draws the box right of the options and below the last one).
private func scanPrompt(_ screen: String, window: Int) -> (lines: [String], options: [PromptOption], indices: [Int], marked: Int?, preview: Bool)? {
    let line = #/^[ \u{a0}]*(❯[ \u{a0}]*)?(\d+)\.[ \u{a0}]+(.+)$/#
    let trim = CharacterSet(charactersIn: " \u{a0}\t\r│")
    let all = screen.split(separator: "\n").map { $0.trimmingCharacters(in: trim) }
        .filter { !$0.isEmpty && !$0.hasSuffix("any key to stay") } // "auto-continue in 20s · any key to stay" ticks under the footer
    let lines = Array(all.suffix(window))
    guard inputBoxTop(lines) == nil else { return nil }
    var run: [PromptOption] = []
    var runIdx: [Int] = []
    var markedNo: Int?
    var best: [PromptOption] = []
    var bestIdx: [Int] = []
    var bestMarked: Int?
    var bestEnd = -1
    var runPreview = false, bestPreview = false
    let previewCol = #/[ \u{a0}]{2,}[│┌└├].*$/#
    for (i, s) in lines.enumerated() {
        guard let m = try? line.wholeMatch(in: s), let n = Int(m.2), n <= 9 else {
            if let m = try? line.wholeMatch(in: s), let n = Int(m.2), n > 9 { run = []; runIdx = []; markedNo = nil }
            continue
        }
        if n == 1 { run = []; runIdx = []; markedNo = nil; runPreview = false }
        guard n == run.count + 1 else { run = []; runIdx = []; markedNo = nil; continue }
        var label = String(m.3)
        if label.firstMatch(of: previewCol) != nil { label = label.replacing(previewCol, with: ""); runPreview = true }
        run.append(PromptOption(number: n, label: label.trimmingCharacters(in: trim)))
        runIdx.append(i)
        if m.1 != nil { markedNo = n }
        if run.count >= 2 && (markedNo != nil || bestMarked == nil) { best = run; bestIdx = runIdx; bestMarked = markedNo; bestEnd = i; bestPreview = runPreview }
    }
    // A preview box runs on below the last option (plus its "Notes:" line); no input box (❯ line) may sit in between.
    let near = bestEnd >= lines.count - 4 || bestPreview && !lines.dropFirst(bestEnd + 1).contains { $0.hasPrefix("❯") }
    guard let first = bestIdx.first, near,
          // The ❯ sits on an option, or below them on a multi-select's Next/Submit row.
          lines[first...].contains(where: { $0.hasPrefix("❯") }),
          // A numbered draft in the input box: a ❯ line between the box's two rules.
          !bestIdx.contains(where: { i in
              i > 0 && lines[i].hasPrefix("❯") && lines[i - 1].hasPrefix("───") && lines.dropFirst(i + 1).contains { $0.hasPrefix("───") }
          }) else { return nil }
    return (lines, best, bestIdx, bestMarked, bestPreview)
}

/// Observed in Claude Code 2.1.299: Shift-Tab (BTab) moves to the previous question chip, ticks kept,
/// and also leaves the review step. Left does the same; BTab chosen since it never moves a cursor.
let promptBackKey = "BTab"

/// Keys to move from chip `cur` to chip `k` (Tab forward, BTab back); nil when equal or forward from review.
func tabKeys(from cur: Int, to k: Int, review: Bool) -> [String]? {
    if k > cur { return review ? nil : Array(repeating: "Tab", count: k - cur) }
    return k < cur ? Array(repeating: promptBackKey, count: cur - k) : nil
}

struct PromptCardOption: Equatable {
    enum Role: Equatable { case normal, deny, freeText }
    let number: Int
    var label: String
    var detail: String? = nil
    var role: Role = .normal
    /// Multi-select checkbox state; nil on rows without a checkbox.
    var checked: Bool? = nil
}

struct PromptTab: Equatable {
    let label: String
    let done: Bool
}

struct PromptCard: Equatable {
    enum Kind: Equatable { case permission, question }
    var title: String? = nil
    var purpose: String? = nil
    var body: String? = nil
    var options: [PromptOption]
    var kind: Kind
    var header: String? = nil
    var progress: String? = nil
    var question: String? = nil
    /// `question` with its paragraphs, lists and labels kept (see briefBlocks).
    var questionBlocks: [BriefBlock] = []
    var items: [PromptCardOption] = []
    var highlighted: Int? = nil
    var multiSelect = false
    /// Question chips in order, the Submit chip last when the screen shows one.
    var tabs: [PromptTab] = []
    /// Index into `tabs` of the question on screen (the Submit chip on the review step).
    var currentTab: Int? = nil
    /// The submit step after the last of several questions; `body` is the screen's answer summary.
    var review = false
    /// The preview box Claude Code draws for the option its ❯ is on (options with `preview`), as plain lines.
    var preview: String? = nil
}

/// Optimistic checkbox state: a pending toggle wins until the screen agrees, then it drops.
func mergeChecked(screen: [Int: Bool], pending: [Int: Bool]) -> (shown: [Int: Bool], pending: [Int: Bool]) {
    var shown = screen, left = pending
    for (n, v) in pending { if screen[n] == v { left[n] = nil } else { shown[n] = v } }
    return (shown, left)
}

/// What makes two cards "the same prompt" (excludes `highlighted`, which follows the TUI's cursor).
struct PromptIdentity: Equatable {
    let kind: PromptCard.Kind
    let text: [String?]
    let labels: [String]
}
func promptIdentity(_ c: PromptCard) -> PromptIdentity {
    PromptIdentity(kind: c.kind, text: [c.title, c.question, c.body], labels: c.items.map(\.label) + c.options.map(\.label))
}

private func isRule(_ s: String, _ ch: Character) -> Bool { s.count >= 10 && s.allSatisfy { $0 == ch } }

/// serve's questions for the dialog on screen: the pending AskUserQuestion approval, else the transcript's
/// unanswered question block. nil while another tool's approval is pending.
func pendingQuestions(approval: OrchestratorApproval?, blocks: [ChatBlock]) -> [AskQuestion]? {
    if let a = approval {
        guard a.tool == "AskUserQuestion" else { return nil }
        if let q = a.questions, !q.isEmpty { return q }
    }
    return blocks.last { $0.name == "AskUserQuestion" && $0.answers == nil && $0.questions?.isEmpty == false }?.questions
}

private typealias PromptScan = (lines: [String], options: [PromptOption], indices: [Int], marked: Int?, preview: Bool)

private func textKey(_ s: some StringProtocol) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }

/// The card for a question dialog, built from serve's `questions`. The screen only says which question is up,
/// where the ❯ is and which boxes are ticked. nil when the dialog on screen is none of them.
private func questionCard(_ sc: PromptScan, _ qs: [AskQuestion], screen: String) -> PromptCard? {
    let first = sc.indices[0]
    let ruleAbove = (0..<first).reversed().first { isRule(sc.lines[$0], "─") }
    let region = Array(sc.lines[((ruleAbove ?? -1) + 1)..<first])
    // Screen rows without their checkbox, and the ticks.
    var rows: [String] = [], ticks: [Int: Bool] = [:]
    for o in sc.options {
        if let m = o.label.wholeMatch(of: #/\[( |✔|x|X)\] (.*)/#) { rows.append(String(m.2)); ticks[o.number] = m.1 != " " }
        else { rows.append(o.label) }
    }
    let chipIdx = region.firstIndex { $0.contains("Submit") }
    var tabs = qs.map { q -> PromptTab in
        let h = q.header ?? ""
        return PromptTab(label: h, done: chipIdx.map { region[$0].contains("\(h) ✔") || region[$0].contains("☒ \(h)") } ?? false)
    }
    if qs.count > 1 { tabs.append(PromptTab(label: "Submit", done: false)) }

    // ponytail: a question too long for the 40-line window is told apart by its first option label only.
    let shown = textKey(region.joined())
    let byText = qs.indices.map { ($0, textKey((qs[$0].question ?? "").prefix { $0 != "\n" })) }
        .filter { !$0.1.isEmpty && shown.contains($0.1) }.max { $0.1.count < $1.1.count }?.0
    if qs.count > 1, rows == ["Submit answers", "Cancel"] {
        var card = PromptCard(options: sc.options, kind: .question, items: sc.options.map { PromptCardOption(number: $0.number, label: $0.label) },
                              highlighted: sc.marked)
        let summary = region.dropFirst((chipIdx ?? -1) + 1)
        card.body = summary.isEmpty ? nil : summary.joined(separator: "\n")
        card.tabs = tabs
        card.currentTab = tabs.count - 1
        card.review = true
        return card
    }
    let byLabel = qs.firstIndex { q in
        guard let l = q.options?.first?.label, !l.isEmpty, !rows[0].isEmpty else { return false }
        return l.hasPrefix(rows[0]) || rows[0].hasPrefix(l)
    }
    guard let cur = byText ?? byLabel else { return nil }
    let q = qs[cur]
    let multi = q.multiSelect ?? false
    var items = (q.options ?? []).enumerated().map { i, o in
        PromptCardOption(number: i + 1, label: o.label ?? "", detail: o.description.flatMap { $0.isEmpty ? nil : $0 },
                         checked: multi ? ticks[i + 1] ?? false : nil)
    }
    // The preview layout has no free-text row.
    if !sc.preview || sc.options.count > items.count {
        items.append(PromptCardOption(number: items.count + 1, label: "Type something else", role: .freeText))
    }
    var card = PromptCard(options: items.map { PromptOption(number: $0.number, label: $0.label) }, kind: .question,
                          items: items, highlighted: sc.marked)
    card.header = q.header.flatMap { $0.isEmpty ? nil : $0 }
    card.progress = qs.count > 1 ? "\(cur + 1) of \(qs.count)" : nil
    card.question = q.question
    card.questionBlocks = briefBlocks((q.question ?? "").components(separatedBy: "\n"), hardBreaks: true)
    card.multiSelect = multi
    card.tabs = tabs
    card.currentTab = cur
    if sc.preview { card.preview = promptPreview(screen: screen) }
    return card
}

/// nil when no prompt is on screen. With serve's `questions` the question card comes from them; any other
/// dialog is read as a permission card.
// ponytail: a question dialog that shows before serve's approval arrives is a permission-style card until it does.
func detectPromptCard(screen: String, questions: [AskQuestion]? = nil) -> PromptCard? {
    guard let sc = scanPrompt(screen, window: 40) else { return nil }
    if let qs = questions, !qs.isEmpty, let c = questionCard(sc, qs, screen: screen) { return c }
    let lines = sc.lines
    let first = sc.indices[0]
    var card = PromptCard(options: sc.options, kind: .permission,
                          items: sc.options.map { PromptCardOption(number: $0.number, label: $0.label) }, highlighted: sc.marked)
    // Only a label that means "cancel" is drawn as the red deny pill; anything else stays normal.
    let cancels: (String) -> Bool = { l in ["no", "cancel", "reject"].contains { l.lowercased().hasPrefix($0) } }
    if let d = card.items.lastIndex(where: { cancels($0.label) }) { card.items[d].role = .deny }
    if first > 0 {
        card.question = lines[first - 1]
        if let r = (0..<(first - 1)).reversed().first(where: { isRule(lines[$0], "─") }) {
            let block = lines[(r + 1)..<(first - 1)].filter { !$0.hasPrefix("Tip:") }
            card.title = block.first
            let dashes = block.indices.filter { isRule(block[$0], "╌") }
            card.purpose = block.dropFirst().prefix { !isRule($0, "╌") }.first
            if dashes.count >= 2 {
                let body = block[(dashes[0] + 1)..<dashes[1]]
                // ponytail: a body whose lines all start with a line number is an Edit/Write diff and is dropped;
                // confirm against real Edit/Write captures.
                let numbered = body.allSatisfy { $0.wholeMatch(of: #/\d+\s.*/#) != nil }
                card.body = body.isEmpty || numbered ? nil : body.joined(separator: "\n")
            }
        }
    }
    return card
}

/// The inside of the preview box right of the options: the box opens on the first option's line (┌ at some column) and
/// closes on the first └ below at that column. Lines keep their indentation; trailing blank lines dropped.
// ponytail: columns counted in Characters, so a wide glyph (CJK, emoji) left of the box shifts the cut.
func promptPreview(screen: String) -> String? {
    let raw = screen.split(separator: "\n", omittingEmptySubsequences: false).map { Array($0) }
    let option = #/^[ \u{a0}]*(❯[ \u{a0}]*)?1\.[ \u{a0}]/#
    guard let top = raw.lastIndex(where: { String($0).firstMatch(of: option) != nil && $0.contains("┌") }),
          let col = raw[top].firstIndex(of: "┌"),
          let bottom = raw[(top + 1)...].firstIndex(where: { $0.count > col && $0[col] == "└" }) else { return nil }
    var body = raw[(top + 1)..<bottom].map { l -> String in
        guard l.count > col + 1 else { return "" }
        var s = Array(l[(col + 1)...])
        if let r = s.lastIndex(of: "│") { s = Array(s[..<r]) }
        if s.first == " " { s.removeFirst() }
        return String(String(s).reversed().drop { $0 == " " || $0 == "\u{a0}" }.reversed())
    }
    while body.last?.isEmpty == true { body.removeLast() }
    return body.isEmpty ? nil : body.joined(separator: "\n")
}

/// Pill text for a permission option; the full label stays the tooltip.
func shortLabel(_ label: String) -> String {
    var s = label
    if let r = s.range(of: " · ") { s = String(s[..<r.lowerBound]) }
    if let r = s.range(of: #"\s*\([^)]*\)$"#, options: .regularExpression) { s.removeSubrange(r) }
    if s == "Yes" { return "Allow" }
    if s.hasPrefix("No") { return "Deny" }
    if let m = s.wholeMatch(of: #/Yes, and always allow access to (.+?) from this project/#) { return "Always in \(m.1)" }
    if s.contains("switch to auto mode") { return "Auto mode" }
    if s.hasPrefix("Yes, allow all edits") { return "All edits" }
    if let m = s.wholeMatch(of: #/Yes, and don't ask again for (.+)/#) { return "Always: \(m.1)" }
    for p in ["Yes, and ", "Yes, "] where s.hasPrefix(p) {
        s = String(s.dropFirst(p.count))
        return s.prefix(1).uppercased() + s.dropFirst()
    }
    return s.count > 22 ? String(s.prefix(21)) + "…" : s
}

/// Move the ❯ highlight by delta within the option numbers, clamped.
func moveHighlight(_ current: Int?, by delta: Int, in numbers: [Int]) -> Int? {
    guard !numbers.isEmpty else { return nil }
    guard let c = current, let i = numbers.firstIndex(of: c) else { return numbers[0] }
    return numbers[max(0, min(numbers.count - 1, i + delta))]
}

enum PromptKey: Equatable { case answer(Int), escape, up, down, select, pass }

func promptKey(keyCode: UInt16, characters: String?, commandLike: Bool, editingText: Bool, kind: PromptCard.Kind, numbers: Set<Int>) -> PromptKey {
    if editingText || commandLike { return .pass }
    if keyCode == 53 { return .escape }
    if let c = characters, c.count == 1, let n = Int(c), (1...9).contains(n), numbers.contains(n) { return .answer(n) }
    if kind == .question {
        switch keyCode {
        case 126: return .up
        case 125: return .down
        case 36, 76: return .select
        default: break
        }
    }
    return .pass
}

/// False when answering with `keys` only moves to another step of the same prompt (next question, review), so the card stays up.
func hidesOnAnswer(_ c: PromptCard, keys: [String]) -> Bool {
    if keys.last == "Tab" || keys.last == promptBackKey { return false }
    return !(c.kind == .question && !c.review && c.tabs.filter { $0.label != "Submit" }.count > 1)
}

/// Keys behind a multi-select card's Next/Submit button (probed on 2.1.340). With the ❯ on the Next/Submit row
/// (highlighted nil) Tab does nothing and Enter confirms. Elsewhere Tab goes to the next question; a lone
/// question's Tab only moves onto Submit, so Enter follows.
func nextKeys(_ c: PromptCard) -> [String] {
    if c.highlighted == nil { return ["Enter"] }
    return c.tabs.filter { $0.label != "Submit" }.count > 1 ? ["Tab"] : ["Tab", "Enter"]
}

/// Tab/BTab are ignored on a multi-select's Next row, so step back up onto an option first.
func chipKeys(_ c: PromptCard, to k: Int) -> [String]? {
    guard let cur = c.currentTab, let keys = tabKeys(from: cur, to: k, review: c.review) else { return nil }
    return c.multiSelect && c.highlighted == nil ? ["Up", "Up"] + keys : keys
}

/// Keys that put the ❯ on the free-text row `n`. Single-select: its number. Multi-select: the number only
/// ticks the box there, so walk with the arrows.
func freeTextKeys(_ c: PromptCard, number n: Int) -> [String] {
    guard c.multiSelect else { return [String(n)] }
    guard let h = c.highlighted else { return ["Up"] }
    return Array(repeating: h < n ? "Down" : "Up", count: abs(n - h))
}

/// The free-text row is an inline input on the same screen: freeTextKeys only moves the ❯ onto it (prompt
/// identity unchanged). Ready to type once the ❯ is there.
func freeTextFocused(_ c: PromptCard?, number: Int) -> Bool {
    guard let c, c.kind == .question else { return false }
    return c.highlighted == number && c.items.contains { $0.number == number && $0.role == .freeText }
}
