// Phase 5 owns: ChatBlock decoding, /api/chat/blocks merge, inputLine parse.
import Foundation

struct ChatDiffHunk: Decodable, Equatable {
    let oldStart: Int?
    let newStart: Int?
    let lines: [String]?
}

/// One /api/chat/blocks entry. Only id and kind are required; every other field is lossy (wrong type -> nil).
struct ChatBlock: Decodable, Equatable, Identifiable {
    enum Kind: String { case user, tool, prose }
    let id: String
    let kind: Kind
    let text: String?
    let name: String?
    let target: String?
    let result: String?
    let added: Int?
    let removed: Int?
    let diff: [ChatDiffHunk]?
    let description: String?
    /// AskUserQuestion only, from serve: the questions, and the answers (nil = waiting, [] = dismissed). Absent on older serves.
    let questions: [AskQuestion]?
    let answers: [AskAnswer]?

    private enum CodingKeys: String, CodingKey { case id, kind, text, name, target, result, added, removed, diff, description, questions, answers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let s = try? c.decode(String.self, forKey: .id) { id = s }
        else if let n = try? c.decode(Int.self, forKey: .id) { id = String(n) }
        else { throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "id") }
        guard let k = Kind(rawValue: try c.decode(String.self, forKey: .kind)) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "kind")
        }
        kind = k
        text = try? c.decodeIfPresent(String.self, forKey: .text)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        result = try? c.decodeIfPresent(String.self, forKey: .result)
        added = try? c.decodeIfPresent(Int.self, forKey: .added)
        removed = try? c.decodeIfPresent(Int.self, forKey: .removed)
        diff = try? c.decodeIfPresent([ChatDiffHunk].self, forKey: .diff)
        description = try? c.decodeIfPresent(String.self, forKey: .description)
        questions = (try? c.decodeIfPresent([LossyAsk<AskQuestion>].self, forKey: .questions))?.compactMap(\.value)
        answers = (try? c.decodeIfPresent([LossyAsk<AskAnswer>].self, forKey: .answers))?.compactMap(\.value)
    }
}

/// Serve's one-line tool description (first line, trimmed); nil for non-tools, missing or blank.
func toolDescription(_ b: ChatBlock) -> String? {
    guard b.kind == .tool, let d = b.description else { return nil }
    let first = d.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    return first
}

private struct LossyChatBlock: Decodable {
    let value: ChatBlock?
    init(from decoder: Decoder) throws { value = try? ChatBlock(from: decoder) }
}

private struct ChatBlocksEnvelope: Decodable {
    let running: Bool?
    let blocks: [LossyChatBlock]?
}

/// Accepts `{running, blocks}` or a bare array; drops unknown kinds and malformed blocks.
func decodeChatBlocks(_ data: Data) -> (running: Bool?, blocks: [ChatBlock])? {
    let d = JSONDecoder()
    // `blocks` is required: `{}` or `{"error":…}` is a failure (chatTail fallback), not an empty transcript.
    if let e = try? d.decode(ChatBlocksEnvelope.self, from: data), let b = e.blocks {
        return (e.running, b.compactMap(\.value))
    }
    if let a = try? d.decode([LossyChatBlock].self, from: data) { return (nil, a.compactMap(\.value)) }
    return nil
}

func mergeChatBlocks(_ existing: [ChatBlock], _ incoming: [ChatBlock], reset: Bool, cap: Int = 200) -> (blocks: [ChatBlock], appended: Bool) {
    // Reset de-dups like the append path (repeated JSONL lines, 7 vs "7") so ForEach ids stay unique.
    if reset { return (mergeChatBlocks([], incoming, reset: false, cap: cap).blocks, false) }
    var out = existing
    var appended = false
    // An unknown block goes right after the incoming block before it, so a filled gap ([A, C] + [A, B, C]) lands in
    // place; a leading unknown one goes before the first incoming block we hold, else at the end.
    // ponytail: O(n²) firstIndex scans; n is capped at 200 + one batch.
    for (j, b) in incoming.enumerated() {
        if let i = out.firstIndex(where: { $0.id == b.id }) { out[i] = b; continue }
        let at = j > 0 ? out.firstIndex { $0.id == incoming[j - 1].id }.map { $0 + 1 }
            : incoming.dropFirst().lazy.compactMap { n in out.firstIndex { $0.id == n.id } }.first
        out.insert(b, at: at ?? out.count)
        appended = true
    }
    return (Array(out.suffix(cap)), appended)
}

/// A full fetch that began when the store held `snapshot` and lands when it holds `current` (the stream may have
/// added or updated blocks meanwhile). It is a /clear only when it lacks the snapshot's last block, never because
/// of blocks that arrived after it started. Blocks that changed during the fetch keep their newer copy.
func mergeFullFetch(current: [ChatBlock], snapshot: [ChatBlock], incoming: [ChatBlock], cap: Int = 200) -> [ChatBlock] {
    let fresh = current.filter { !snapshot.contains($0) }
    let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
    let inc = incoming.map { byID[$0.id] ?? $0 }
    let cleared = !incoming.contains { $0.id == snapshot.last?.id }
    // A /clear keeps only what the stream sent after the fetch began, after the new conversation.
    if cleared { return mergeChatBlocks(mergeChatBlocks([], inc, reset: false).blocks, fresh, reset: false, cap: cap).blocks }
    return mergeChatBlocks(current, inc, reset: false, cap: cap).blocks
}

/// A non-empty since-response sharing no id with what we hold is ambiguous: serve didn't know `since`
/// (/clear, new transcript, >80 missed; it then sends its last 80) or `since` was a non-tool block with
/// new blocks after it. The caller resolves it with a full fetch.
func blocksDiscontinuous(sinceSent: Bool, incoming: [ChatBlock], existing: [ChatBlock]) -> Bool {
    guard sinceSent, !incoming.isEmpty else { return false }
    let have = Set(existing.map(\.id))
    return !incoming.contains { have.contains($0.id) }
}

// ponytail: duplicates chatTail's box rule (Models is not Phase 5's file); merge them when Models is free.
func parseInputLine(screen: String) -> String? {
    let junk = CharacterSet(charactersIn: " \u{a0}\t\r")
    let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).compactMap { line -> String? in
        var s = Substring(line)
        while let l = s.unicodeScalars.last, junk.contains(l) { s = s.dropLast() }
        return s.isEmpty ? nil : String(s)
    }
    let edge = CharacterSet(charactersIn: " \u{a0}")
    func isRule(_ s: String) -> Bool { s.trimmingCharacters(in: edge).hasPrefix("───") }
    guard let top = lines.indices.last(where: { i in
        isRule(lines[i]) && i + 1 < lines.count && lines[i + 1].trimmingCharacters(in: edge).hasPrefix("❯")
            && lines[(i + 2)...].contains(where: isRule)
    }) else { return nil }
    var parts: [String] = []
    for l in lines[(top + 1)...] {
        if isRule(l) { break }
        var t = l.trimmingCharacters(in: edge)
        if parts.isEmpty { t = String(t.dropFirst()).trimmingCharacters(in: edge) }
        if !t.isEmpty { parts.append(t) }
    }
    return parts.joined(separator: " ")
}

// ponytail: Phase A heuristic (R-04). A draft is box text seen changing from one non-empty value to another
// while the notch field is not editing; a suggestion appears in one step from empty and then stays static.
// A suggestion swapping to a different suggestion is misread as a draft; Phase 8's serve `suggested` flag replaces this.
func boxIsDraft(previous: String?, current: String?, wasDraft: Bool, editing: Bool) -> Bool {
    guard let current, !current.isEmpty else { return false }
    if editing { return wasDraft }
    if let previous, !previous.isEmpty, previous != current { return true }
    return wasDraft
}

func clearToCaret(_ text: String, caretUTF16: Int?) -> String {
    guard let caret = caretUTF16, caret < text.utf16.count else { return "" }
    if caret <= 0 { return text }
    let loc = (text as NSString).rangeOfComposedCharacterSequence(at: caret).location
    return String(text[String.Index(utf16Offset: loc, in: text)...])
}

/// "✻ Brewed for 2m 4s" when the last conversation line is the finished-turn line, else nil.
func parseIdleStatus(screen: String) -> String? {
    guard let last = chatTail(screen: screen, maxLines: 1).last else { return nil }
    let s = last.trimmingCharacters(in: CharacterSet(charactersIn: " \u{a0}"))
    guard let g = s.first, "✻✢✳✶✽✺✹".contains(g), s.contains(" for "), !s.contains("esc to interrupt") else { return nil }
    return s.split(separator: "·", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces) }
}

func toolTargetDisplay(name: String?, target: String?) -> String {
    guard let t = target else { return "" }
    return t.hasPrefix("/") && !t.contains(" ") ? (t as NSString).lastPathComponent : t
}

func toolResultDisplay(name: String?, result: String?, added: Int?) -> String? {
    guard var r = result, added == nil else { return nil }
    var more: Int?
    if r.hasSuffix(" lines)"), let o = r.range(of: " (+", options: .backwards),
       let n = Int(r[o.upperBound...].dropLast(" lines)".count)) { more = n; r = String(r[..<o.lowerBound]) }
    if name == "Read", r != "(no output)", !r.hasPrefix("error:") {
        let n = (more ?? 0) + 1
        return n == 1 ? "1 line" : "\(n) lines"
    }
    return r
}

func toolResultIsError(_ s: String?) -> Bool { s?.hasPrefix("error:") ?? false }

/// Colour of a tool row's ⏺ marker: no result yet = running, "error:" = error, anything else = done.
enum ToolMarker: Equatable { case running, done, error }
func toolMarker(result: String?) -> ToolMarker {
    guard let result else { return .running }
    return toolResultIsError(result) ? .error : .done
}

/// The assistant's prose since the last user message (all of it when there is none), trimmed, blanks dropped,
/// joined by blank lines: the context a question/permission card refers to. nil when there is none.
func latestAssistantProse(_ blocks: [ChatBlock]) -> String? {
    let since = blocks.lastIndex { $0.kind == .user }.map { blocks.index(after: $0) } ?? blocks.startIndex
    let parts = blocks[since...].filter { $0.kind == .prose }
        .compactMap { $0.text?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
}

/// The `⏺` prose right above a prompt dialog on the tmux screen. Claude Code writes a turn's assistant lines to
/// the transcript only once the prompt is answered, so this is the only place the lead-in exists meanwhile.
/// Skips the pending tool's own row; stops at another tool row, the user's ❯ echo, or any other element.
/// Soft wraps are re-joined by terminal width (the rule's length); blank lines stay paragraph breaks.
// ponytail: width heuristic counts Characters, so wide glyphs (CJK, emoji) can leave a stray line break.
func screenLeadIn(screen: String) -> String? {
    let lines = screenLines(screen)
    func isRule(_ s: String) -> Bool { s.hasPrefix("───") }
    guard let mark = lines.lastIndex(where: { $0.hasPrefix("⏺") }),
          let top = lines[mark...].firstIndex(where: isRule) else { return nil }
    let width = lines[top].count
    // Elements start at column 0; Claude Code indents their continuation lines.
    let starts = lines.indices.filter { $0 < top && !lines[$0].isEmpty && !lines[$0].hasPrefix(" ") }
    var paragraphs: [String] = []
    for (k, s) in starts.enumerated().reversed() {
        let first = lines[s]
        guard first.hasPrefix("⏺") else { break }
        let isTool = first.range(of: #"^⏺ [^\s(]+\("#, options: .regularExpression) != nil || isToolSummary(first)
        if isTool { if paragraphs.isEmpty { continue } else { break } }
        let end = k + 1 < starts.count ? starts[k + 1] : top
        let t = rejoinElement(lines[s..<end], width: width, firstIsMark: true)
        if !t.isEmpty { paragraphs.insert(t, at: 0) }
    }
    return paragraphs.isEmpty ? nil : paragraphs.joined(separator: "\n\n")
}

/// The screen as trimmed lines. Claude Code blinks the ⏺ of a running tool element: on the "off" frames the marker is two
/// spaces, so the tool's header (a summary, or any line directly above its ⎿ result) looks like a continuation of the prose
/// above it. Those headers get their ⏺ back, so the element split sees the same shape on every frame.
func screenLines(_ screen: String) -> [String] {
    var lines = screen.split(separator: "\n", omittingEmptySubsequences: false).map {
        String($0.replacingOccurrences(of: "\u{a0}", with: " ").reversed().drop { $0 == " " }.reversed())
    }
    for i in lines.indices where lines[i].hasPrefix("  ") && !lines[i].hasPrefix("   ") {
        let body = String(lines[i].dropFirst(2))
        if isToolSummary(body) || i + 1 < lines.count && lines[i + 1].hasPrefix("  ⎿") && !body.hasPrefix("⎿") { lines[i] = "⏺ " + body }
    }
    return lines
}

/// One screen element's lines as text: soft wraps (line filled to the terminal width) re-joined, blank lines kept as paragraph breaks.
private func rejoinElement(_ els: ArraySlice<String>, width: Int, firstIsMark: Bool) -> String {
    var text = "", prevLen = 0
    for (i, l) in els.enumerated() {
        let body = i == 0 && firstIsMark ? String(l.dropFirst(2)) : String(l.drop { $0 == " " })
        if body.isEmpty { if !text.isEmpty, !text.hasSuffix("\n\n") { text += "\n\n" }; prevLen = 0; continue }
        let word = body.prefix { $0 != " " }.count
        if !text.isEmpty && !text.hasSuffix("\n\n") { text += prevLen + 1 + word > width - 1 ? " " : "\n" }
        text += body
        prevLen = l.count
    }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Claude Code's collapsed tool summary ("⏺ Ran 2 shell commands (ctrl+o to expand)"): a tool element, never prose.
func isToolSummary(_ line: String) -> Bool {
    let l = line.hasPrefix("⏺ ") ? String(line.dropFirst(2)) : line
    // A running tool's progress line: "Calling Shopify…", "Searching the web…" (short, one line, ends in an ellipsis).
    if l.count <= 80, l.range(of: #"^[A-Z][a-z]+ing\b[^.!?\n]*(…|\.\.\.)$"#, options: .regularExpression) != nil { return true }
    return l.range(of: #"^[A-Z][a-z]+( for)? (\d+|a|an) (shell commands?|commands?|files?|patterns?|searche?s?|director(y|ies)|lines?|edits?|MCP tools?|tools?|agents?)\b[^.!?]*$"#, options: .regularExpression) != nil
}

private func proseKey(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init)) }

/// Whether one transcript prose block already holds this screen text. Head and tail must both match inside a single
/// block, so an earlier block that merely opens the same way ("Let me check ...") doesn't hide new text.
func proseHeld(_ part: String, in blocks: [ChatBlock]) -> Bool {
    let k = proseKey(part)
    let head = String(k.prefix(40)), tail = String(k.suffix(40))
    let since = blocks.lastIndex { $0.kind == .user }.map { blocks.index(after: $0) } ?? blocks.startIndex
    return blocks[since...].contains { b in
        guard b.kind == .prose, let t = b.text else { return false }
        let bk = proseKey(t)
        return bk.contains(head) && bk.contains(tail)
    }
}

/// The screen lead-in while the transcript doesn't hold it yet (nil once its prose block has arrived).
func heldLeadIn(screen: String, blocks: [ChatBlock]) -> String? {
    guard let lead = screenLeadIn(screen: screen) else { return nil }
    return lead.components(separatedBy: "\n\n").allSatisfy({ proseHeld($0, in: blocks) }) ? nil : lead
}

/// Claude Code's footer says "esc to interrupt" for as long as a turn runs. Its spinner line is hidden while text streams,
/// so the spinner (and serve's `live`, read off it) alone take a turn writing a long reply for over (quick fli: the 3 s
/// end-of-turn grace then dropped the text that leads in to a question, and it stayed ignored while the question was up).
func screenBusy(_ screen: String) -> Bool {
    screen.split(separator: "\n").filter { !$0.allSatisfy(\.isWhitespace) }.suffix(8).contains { $0.contains("esc to interrupt") }
}

/// What Claude wrote this turn before the question on screen: the turn's transcript prose, then the text the transcript
/// doesn't hold yet (the live row, else the screen right above the dialog). nil when there is none.
func questionLeadIn(blocks: [ChatBlock], live: String?, screen: String) -> String? {
    let parts = [latestAssistantProse(blocks), live ?? heldLeadIn(screen: screen, blocks: blocks)].compactMap { $0 }
    return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
}

/// The turn's tool calls so far (since the user's last message), the question itself left out.
func turnTools(_ blocks: [ChatBlock]) -> [ChatBlock] {
    let since = blocks.lastIndex { $0.kind == .user }.map { $0 + 1 } ?? 0
    return blocks[since...].filter { $0.kind == .tool && $0.name != "AskUserQuestion" }
}

/// Index of the rule above the input box (the `❯` line that is not a numbered option); nil while a dialog replaces the box.
private func inputBoxTop(_ lines: [String]) -> Int? {
    lines.indices.last(where: { i in
        guard lines[i].hasPrefix("───"), i + 1 < lines.count else { return false }
        let n = lines[i + 1].trimmingCharacters(in: .whitespaces)
        return n.hasPrefix("❯") && n.range(of: #"^❯\s*\d+\."#, options: .regularExpression) == nil
    })
}

/// Whether the end-of-turn grace may run (and drop the live row): turn over, a row showing, no card, and the input box back on
/// screen. A dialog (question card, however its footer wraps or its prompt parses) holds text Claude Code hasn't written yet.
func liveEndDue(working: Bool, hasRow: Bool, cardUp: Bool, screen: String) -> Bool {
    !working && hasRow && !cardUp && (screen.isEmpty || inputBoxTop(screenLines(screen)) != nil)
}

/// The reply being written right now, read off the tmux screen: every `⏺` prose element of the turn above the
/// input box that the transcript doesn't hold yet (tool rows and the spinner are skipped). headCut = the first
/// `⏺` scrolled out of the capture, so the head must come from an earlier screen (see mergeLiveReply).
/// nil while a dialog is up (no input box under the text) or when there is nothing.
func screenLiveReply(screen: String, blocks: [ChatBlock]) -> (text: String, headCut: Bool)? {
    let lines = screenLines(screen)
    func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
    guard let top = inputBoxTop(lines) else { return nil }
    let width = lines[top].count
    let starts = lines.indices.filter { $0 < top && !lines[$0].isEmpty && !lines[$0].hasPrefix(" ") }
    var parts: [String] = [], headCut = false, stopped = false
    for (k, s) in starts.enumerated().reversed() {
        let first = lines[s]
        let end = k + 1 < starts.count ? starts[k + 1] : top
        if parts.isEmpty, let c = first.first, "✻✢✳✶✽✺✹·*".contains(c) { continue }
        guard first.hasPrefix("⏺") else { stopped = true; break }
        let isTool = first.range(of: #"^⏺ [^\s(]+\("#, options: .regularExpression) != nil
            || isToolSummary(first) || lines[(s + 1)..<end].contains { trimmed($0).hasPrefix("⎿") }
        if isTool { continue }
        let t = rejoinElement(lines[s..<end], width: width, firstIsMark: true)
        if !t.isEmpty { parts.insert(t, at: 0) }
    }
    if !stopped {
        // Whatever sits above the first column-0 element is the tail of a ⏺ element that scrolled off.
        let cutEnd = starts.first ?? top
        let region = lines[0..<cutEnd]
        if region.contains(where: { !$0.isEmpty }), !region.contains(where: { trimmed($0).hasPrefix("⎿") }) {
            let t = rejoinElement(region, width: width, firstIsMark: false)
            if !t.isEmpty { parts.insert(t, at: 0); headCut = true }
        }
    }
    parts = parts.filter { !proseHeld($0, in: blocks) }
    return parts.isEmpty ? nil : (parts.joined(separator: "\n\n"), headCut)
}

/// Joins a head that scrolled off the capture back on: current's first line is located in the accumulated text and
/// the two must agree from there on.
// ponytail: splices by first-line match; a reply whose first visible line repeats earlier text can splice at the wrong
// place, and anything that scrolled off between two captures (more than ~250 lines in 0.5 s) is lost.
func mergeLiveReply(previous: String?, current: String, headCut: Bool) -> String {
    guard headCut, let previous else { return current }
    let first = String(current.prefix { $0 != "\n" }.prefix(80))
    guard !first.isEmpty, let at = previous.range(of: first, options: .backwards) else { return current }
    let tail = previous[at.lowerBound...]
    return tail.hasPrefix(current) || current.hasPrefix(tail) ? String(previous[..<at.lowerBound]) + current : current
}

/// A live row as paragraphs: blanks, tool summaries, paragraphs the transcript holds, those in `ignore` and repeats dropped, order kept.
private func liveParagraphs(_ paras: [String], blocks: [ChatBlock], ignore: Set<String>) -> [String] {
    var seen = ignore
    return paras.filter { p in
        let k = proseKey(p)
        return !k.isEmpty && !isToolSummary(p) && !proseHeld(p, in: blocks) && seen.insert(k).inserted
    }
}

private func paragraphs(_ s: String?) -> [String] { (s ?? "").components(separatedBy: "\n\n").filter { !$0.isEmpty } }

/// Paragraphs of the previous row that sit above the current text (scrolled off the screen, transcript not caught up).
/// The current first paragraph is located among them by its opening; no match keeps them all.
private func carriedOver(_ prev: [String], before cur: [String]) -> [String] {
    guard let c = cur.first.map(proseKey), !c.isEmpty else { return prev }
    let at = prev.firstIndex { let k = proseKey($0); return !k.isEmpty && (c.hasPrefix(k.prefix(30)) || k.hasPrefix(c.prefix(30))) }
    return at.map { Array(prev[..<$0]) } ?? prev
}

/// Keys of the paragraphs of `text`, for the manager's end-of-turn drop (ignore).
func liveKeys(_ text: String) -> Set<String> { Set(paragraphs(text).map(proseKey)) }

/// The live reply for the next screen. Idle with nothing showing does no parsing; idle with a row showing keeps it
/// (end-of-turn grace) until the transcript block arrives and screenLiveReply drops it.
/// cardUp: a question/permission card is showing; the text above it is the row (Claude Code writes it to the
/// transcript only after the answer), seeded from the screen and kept as it was otherwise.
/// Every result goes through liveParagraphs: each paragraph once, in order, never one the transcript already shows.
/// ignore: paragraphs the row already dropped this turn (end-of-turn grace), so they don't come back from the screen.
func nextLiveReply(previous: String?, screen: String, blocks: [ChatBlock], working: Bool, cardUp: Bool = false, ignore: Set<String> = []) -> String? {
    let prev = paragraphs(previous)
    func result(_ p: [String]) -> String? {
        let l = liveParagraphs(p, blocks: blocks, ignore: ignore)
        return l.isEmpty ? nil : l.joined(separator: "\n\n")
    }
    if cardUp {
        guard let lead = heldLeadIn(screen: screen, blocks: blocks) else { return result(prev) }
        let cur = paragraphs(lead)
        return result(carriedOver(prev, before: cur) + cur)
    }
    if !working && previous == nil { return nil }
    // Nothing on screen (a card just closed, the text scrolled off) but the transcript lacks it: keep the row, never lose text.
    guard let r = screenLiveReply(screen: screen, blocks: blocks) else { return result(prev) }
    let cur = paragraphs(r.text)
    return result(r.headCut ? paragraphs(mergeLiveReply(previous: previous, current: r.text, headCut: true)) : carriedOver(prev, before: cur) + cur)
}

/// Transcript text is untrusted: inline markdown only, links stripped (T-05-01/02). The size cap only bounds a hostile
/// payload; real messages run past 2000 chars (one did, and lost its last line), and a cut ends in "…" so it shows.
let proseCharCap = 20_000
/// Like the terminal: fenced code shows as monospace without its ``` lines, `# Heading` lines show bold.
func proseAttributed(_ s: String) -> AttributedString {
    let plain = s.count > proseCharCap ? s.prefix(proseCharCap) + "…" : s
    var a = AttributedString(), chunk: [String] = [], code = false
    func flush() {
        guard !chunk.isEmpty else { return }
        let t = chunk.joined(separator: "\n")
        if !a.characters.isEmpty { a += AttributedString("\n") }
        if code { var c = AttributedString(t); c.inlinePresentationIntent = .code; a += c }
        else { a += (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t) }
        chunk = []
    }
    for line in plain.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
        if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { flush(); code.toggle(); continue }
        if !code, let m = line.wholeMatch(of: #/#{1,6} +(.+)/#) { chunk.append("**\(m.1)**") } else { chunk.append(line) }
    }
    flush()
    for run in a.runs { a[run.range].link = nil }
    return a
}

struct DiffRow: Equatable {
    enum Kind { case context, removed, added }
    let kind: Kind
    let number: Int?
    let text: String
}

/// Unified-diff hunk lines as numbered rows: context and added show the new line number, removed the old one.
/// A line without a ' '/'-'/'+' prefix ("\ No newline") is context with no number and advances nothing.
func diffRows(_ hunks: [ChatDiffHunk]) -> [DiffRow] {
    var rows: [DiffRow] = []
    for h in hunks {
        var old = h.oldStart, new = h.newStart
        for l in h.lines ?? [] {
            switch l.first {
            case "-": rows.append(DiffRow(kind: .removed, number: old, text: String(l.dropFirst()))); old = old.map { $0 + 1 }
            case "+": rows.append(DiffRow(kind: .added, number: new, text: String(l.dropFirst()))); new = new.map { $0 + 1 }
            case " ": rows.append(DiffRow(kind: .context, number: new, text: String(l.dropFirst()))); old = old.map { $0 + 1 }; new = new.map { $0 + 1 }
            default: rows.append(DiffRow(kind: .context, number: nil, text: l))
            }
        }
    }
    return rows
}

// MARK: - Terminal-style tool activity

/// A transcript row: one block, or a run of consecutive tool calls shown as one activity block.
enum ChatItem: Equatable, Identifiable {
    case block(ChatBlock)
    case tools([ChatBlock])
    var id: String {
        switch self {
        case .block(let b): return b.id
        case .tools(let t): return "tools-" + (t.first?.id ?? "")
        }
    }
}

/// Blocks in order with consecutive tool calls grouped. AskUserQuestion stays its own row: a question is never folded away.
func chatItems(_ blocks: [ChatBlock]) -> [ChatItem] {
    var out: [ChatItem] = []
    for b in blocks {
        let fold = b.kind == .tool && b.name != "AskUserQuestion"
        if fold, case .tools(let t)? = out.last { out[out.count - 1] = .tools(t + [b]) } else { out.append(fold ? .tools([b]) : .block(b)) }
    }
    return out
}

/// serve's target without its " (+N lines)" tail.
private func shortTarget(_ b: ChatBlock) -> String {
    toolTargetDisplay(name: b.name, target: b.target).replacing(#/ \(\+\d+ lines?\)$/#, with: "")
}

/// The live block's heading, present tense like the terminal's: what the newest call is doing, "Thinking…" once it returned.
func activityHeading(_ tools: [ChatBlock], waiting: Bool = false) -> String {
    if waiting { return "Waiting for your answer…" }
    guard let t = tools.last, t.result == nil else { return "Thinking…" }
    let x = shortTarget(t), name = t.name ?? ""
    func on(_ verb: String, _ fallback: String) -> String { verb + " " + (x.isEmpty ? fallback : x) + "…" }
    switch name {
    case "Read", "NotebookRead": return on("Reading", "a file")
    case "Edit", "MultiEdit", "NotebookEdit": return on("Editing", "a file")
    case "Write": return on("Writing", "a file")
    case "Bash": return on("Running", "a command")
    case "Grep", "Glob": return on("Searching for", "files")
    case "WebSearch": return on("Searching the web for", "it")
    case "WebFetch": return on("Fetching", "a page")
    case "Task", "Agent": return on("Running agent:", "a task")
    case "Skill": return on("Running skill", "a skill")
    case "TodoWrite": return "Updating the todo list…"
    default:
        if name.hasPrefix("mcp__") { return "Calling " + (name.split(separator: "_").last.map(String.init) ?? name) + "…" }
        return "Running " + (name.isEmpty ? "a tool" : name) + "…"
    }
}

/// One call as the terminal prints it: "Read(orch.js)", plus its one-line result ("⎿ 120 lines") once back.
func activityLine(_ b: ChatBlock) -> (call: String, result: String?) {
    let x = shortTarget(b)
    let call = (b.name ?? "Tool") + (x.isEmpty ? "" : "(\(x))")
    let r = b.added.map { "+\($0) −\(b.removed ?? 0)" } ?? toolResultDisplay(name: b.name, result: b.result, added: b.added)
    return (call, r)
}

/// The collapsed block's one line, terminal-like: "Read 3 files, ran 2 commands · 1 failed".
func activitySummary(_ tools: [ChatBlock]) -> String {
    let kinds: [(names: Set<String>, verb: String, one: String, many: String)] = [
        (["Read", "NotebookRead"], "read", "file", "files"), (["Edit", "MultiEdit", "Write", "NotebookEdit"], "edited", "file", "files"),
        (["Bash"], "ran", "command", "commands"), (["Grep", "Glob"], "searched", "pattern", "patterns"),
        (["WebSearch", "WebFetch"], "fetched", "page", "pages"), (["Task", "Agent"], "ran", "agent", "agents"),
    ]
    var counts: [(k: Int, n: Int)] = [], other = 0
    for t in tools {
        guard let k = kinds.firstIndex(where: { $0.names.contains(t.name ?? "") }) else { other += 1; continue }
        if let i = counts.firstIndex(where: { $0.k == k }) { counts[i].n += 1 } else { counts.append((k, 1)) }
    }
    var parts = counts.map { "\(kinds[$0.k].verb) \($0.n) \($0.n == 1 ? kinds[$0.k].one : kinds[$0.k].many)" }
    if other > 0 { parts.append("used \(other) \(parts.isEmpty ? "" : "other ")\(other == 1 ? "tool" : "tools")") }
    var s = parts.joined(separator: ", ")
    s = s.prefix(1).uppercased() + s.dropFirst()
    let failed = tools.filter { toolResultIsError($0.result) }.count
    return failed > 0 ? s + " · \(failed) failed" : s
}

// MARK: - Optimistic sends

struct PendingMessage: Equatable, Identifiable {
    enum State { case queued, sending, sent, failed }
    let id: Int
    let text: String
    var state: State
    var sentAt: Date?
    var images: [Data] = []   // PNG bytes
    var paths: [String] = []  // server paths uploaded so far; Retry reuses them
    var files: [FileChip] = [] // uploaded via /api/chat/file
    var resent = false // auto re-sent once already; never again
    /// Last block id when it was queued: only blocks after it can show it arrived.
    var after: String? = nil
    /// A turn ran (or a card was up) after it was sent: Claude Code may have taken it as queued input, which
    /// serve's blocks don't show, so it is never re-sent automatically.
    var turnSeen = false
    var wireText: String { chatTextWithImages(text, paths: paths, files: files.compactMap(\.path)) }
}

func chatTextWithImages(_ text: String, paths: [String], files: [String] = []) -> String {
    ([text.trimmingCharacters(in: .whitespacesAndNewlines)] + paths.map { "[image: \($0)]" } + files.map { "[file: \($0)]" }).filter { !$0.isEmpty }.joined(separator: " ")
}

func normalizeChatText(_ s: String) -> String {
    s.split(whereSeparator: { $0.isWhitespace || $0 == "\u{a0}" }).joined(separator: " ")
}

/// Placeholders Claude Code (or serve) records in place of part of what was typed: a long paste, an image, a file.
let chatPlaceholder = #/\[(?:Pasted text #\d+[^\]]*|Image #\d+|image: [^\]]*|file: [^\]]*)\]/#

/// Whether one transcript user line is this sent message: whitespace-insensitive, and a placeholder in the
/// line stands for any run of the sent text (literal parts must appear in order, first at the start, last at the end).
func chatLineMatches(sent: String, line rawLine: String) -> Bool {
    let want = chatMatchKey(sent.replacing(chatPlaceholder, with: " "))
    let line = unwrapQueuedMessage(rawLine)
    // A longer message wrapped or prefixed by Claude Code (e.g. delivered mid-turn) still counts when whole.
    if want.count >= 12, chatMatchKey(line).contains(want) { return true }
    let parts = line.split(separator: chatPlaceholder, omittingEmptySubsequences: false).map { chatMatchKey(String($0)) }
    guard parts.count > 1 else { return want == chatMatchKey(line) }
    var rest = Substring(want)
    guard rest.hasPrefix(parts[0]) else { return false }
    rest = rest.dropFirst(parts[0].count)
    for p in parts.dropFirst().dropLast() where !p.isEmpty {
        guard let r = rest.range(of: p) else { return false }
        rest = rest[r.upperBound...]
    }
    return rest.hasSuffix(parts[parts.count - 1])
}

/// Claude Code's wrapper for a message typed while it was working ("The user sent a new message while you were
/// working: …" in a system-reminder), removed so the message itself is compared.
func unwrapQueuedMessage(_ s: String) -> String {
    var t = s.replacing(#/<\/?system-reminder>/#, with: " ")
    if let r = t.range(of: "The user sent a new message while you were working:") { t = String(t[r.upperBound...]) }
    if let r = t.range(of: "IMPORTANT: After completing your current task") { t = String(t[..<r.lowerBound]) }
    return t
}

/// Comparison form: whitespace-normalized, case-folded, without a leading markdown marker ("- ", "* ", "> ", "# ", "1. ")
/// on any line, so a message that starts with markdown matches however it was recorded or rendered.
func chatMatchKey(_ s: String) -> String {
    let lines = s.split(whereSeparator: \.isNewline).map { $0.replacing(#/^\s*(?:[-*+>]|#{1,6}|\d+[.)])\s+/#, with: "") }
    return normalizeChatText(lines.joined(separator: " ")).lowercased()
}

/// Whether the text shows anywhere in the transcript after `after` (every block kind and field), i.e. it may have
/// arrived. Unknown anchor (cleared, trimmed): the whole transcript is searched.
func transcriptMentions(_ text: String, blocks: [ChatBlock], after: String?) -> Bool {
    let want = chatMatchKey(unwrapQueuedMessage(text.replacing(chatPlaceholder, with: " ")))
    guard !want.isEmpty else { return false }
    let start = after.flatMap { a in blocks.firstIndex { $0.id == a } }.map { $0 + 1 } ?? 0
    return blocks[start...].contains { b in
        [b.text, b.target, b.result, b.description].contains { $0.map { chatMatchKey(unwrapQueuedMessage($0)).contains(want) } ?? false }
    }
}

/// Slash commands aren't recorded as plain user blocks, so they can't be confirmed (and must never be re-run).
func isChatCommand(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("/") }
func isClearCommand(_ text: String) -> Bool { ["/clear", "/reset", "/new"].contains(normalizeChatText(text).lowercased()) }

/// A /clear (or a new conversation from the terminal) replaced the transcript: rows typed into the old one can't
/// arrive now. Drop the sent rows up to the latest sent /clear row (all sent rows if the clear wasn't ours);
/// rows still to send, and failed ones (the user's call), stay.
func pendingAfterClear(_ pending: [PendingMessage]) -> [PendingMessage] {
    let cut = pending.lastIndex { $0.state == .sent && isClearCommand($0.text) } ?? pending.count
    return pending.enumerated().filter { i, p in p.state != .sent || i > cut }.map(\.element)
}

/// `idleSince`: when the current turn ended, nil while a turn is live. Claude Code records a message sent mid-turn
/// only when it takes the queued input, after the turn, so the stale clock starts at the later of send and turn end.
/// A sent row whose message isn't in the transcript `staleAfter` later is re-sent once (`resent`) only when that is
/// certain to be safe: no turn ran since it was sent (Claude Code takes a message typed mid-turn as queued input,
/// which serve's blocks don't show) and its text appears nowhere after it. Otherwise, or missing again, it fails
/// (Not sent + Retry): never a silent grey row, never a second copy. Several messages queued mid-turn can be
/// recorded as one block, one per line: each line is claimed once.
func reconcilePending(_ pending: [PendingMessage], blocks: [ChatBlock], known: Set<String>, now: Date, idleSince: Date? = .distantPast, staleAfter: TimeInterval = 30) -> (pending: [PendingMessage], known: Set<String>) {
    var known = known
    var taken: [String: Set<Int>] = [:] // lines claimed this pass; -1 = the whole block
    func claim(_ p: PendingMessage) -> Bool {
        let want = p.wireText
        for b in blocks.reversed() where b.kind == .user && (!known.contains(b.id) || taken[b.id] != nil) {
            let t = taken[b.id] ?? []
            if t.contains(-1) { continue }
            let text = b.text ?? ""
            if t.isEmpty && chatLineMatches(sent: want, line: text) { taken[b.id] = [-1]; return true }
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            guard lines.count > 1 else { continue }
            if let i = lines.indices.first(where: { !t.contains($0) && chatLineMatches(sent: want, line: lines[$0]) }) {
                taken[b.id, default: []].insert(i); return true
            }
        }
        return false
    }
    var out: [PendingMessage] = []
    for var p in pending {
        if p.state == .sent, let t = p.sentAt, idleSince.map({ $0 > t }) ?? true { p.turnSeen = true }
        if p.state != .queued {
            if claim(p) { continue }
            if p.state == .sent, let t = p.sentAt, let idle = idleSince, now.timeIntervalSince(max(t, idle)) > staleAfter {
                // ponytail: a command can't be confirmed, so it's dropped as before; upgrade = serve echoing a client id.
                if isChatCommand(p.text) { continue }
                var q = p
                let safe = !p.resent && !p.turnSeen && !transcriptMentions(p.wireText, blocks: blocks, after: p.after)
                if safe { q.state = .queued; q.resent = true } else { q.state = .failed }
                out.append(q)
                continue
            }
        }
        out.append(p)
    }
    known.formUnion(taken.keys)
    return (out, known)
}

extension ChatBlock {
    init(pendingID: String, text: String, kind: Kind = .user) {
        id = pendingID; self.kind = kind; self.text = text
        name = nil; target = nil; result = nil; added = nil; removed = nil; diff = nil; description = nil; questions = nil; answers = nil
    }
}
