// Phase 3 pure helpers; compiled by the swiftc test harness.
import Foundation
import CoreGraphics

/// Extra height the expanded notch adds below the normal open size.
func expandedExtra(screenHeight: CGFloat, openHeight: CGFloat) -> CGFloat {
    max(0, min(300, screenHeight - openHeight - 40))
}

func windowHeight(base: CGFloat, notchHeight: CGFloat, openHeight: CGFloat) -> CGFloat {
    base + max(0, notchHeight - openHeight)
}

/// Window size that holds a notch of `notch` size: never below `base`, grows by the notch's excess over `openHeight`
/// (height) and its width (the expanded notch is wider than the stock window).
func panelSize(notch: CGSize, base: CGSize, openHeight: CGFloat) -> CGSize {
    CGSize(width: max(base.width, notch.width), height: windowHeight(base: base.height, notchHeight: notch.height, openHeight: openHeight))
}

/// New size with the top edge (maxY) and the horizontal centre (midX) kept.
func pinnedFrame(current: CGRect, newSize: CGSize) -> CGRect {
    CGRect(x: current.midX - newSize.width / 2, y: current.maxY - newSize.height, width: newSize.width, height: newSize.height)
}

enum TerminalState: Equatable { case connecting, connected, inUse, unavailable }

/// Maps ttyd's overlay text to a state. nil = terminal not on the page yet.
/// A socket close shows the "Connection Closed" overlay: a second client before ever connecting (in use),
/// or a dropped session after it was connected (unavailable). Whole-line match, so terminal output never counts.
func terminalState(overlayText: String?, previous: TerminalState = .connecting) -> TerminalState {
    guard let t = overlayText else { return .connecting }
    let closed = t.split(separator: "\n").contains { line in
        let l = line.trimmingCharacters(in: .whitespaces)
        return l == "Connection Closed" || l.hasSuffix("to Reconnect")
    }
    guard closed else { return .connected }
    return previous == .connected ? .unavailable : .inUse
}

/// True when a screen point is outside the notch rect (centred on the window, top-pinned).
func isOutsideNotch(point: CGPoint, windowFrame: CGRect, notchWidth: CGFloat, notchHeight: CGFloat) -> Bool {
    let r = CGRect(x: windowFrame.midX - notchWidth / 2, y: windowFrame.maxY - notchHeight, width: notchWidth, height: notchHeight)
    return !r.contains(point)
}

// Phase 4
enum ExpandLevel: Equatable { case open, expanded, terminal }

struct LiveStatus: Equatable {
    let text: String
    let elapsed: TimeInterval?
    var tokens: String? = nil
}

/// Spinner line of a working Claude Code: "✻ Working… (41s · ↑ 1.2k tokens · esc to interrupt)" (old)
/// or "· Waddling… (35s · ↓ 2.3k tokens)" (current).
// ponytail: both formats are assumed; serve's `live` flag (liveStatusFor) covers what the parser misses.
func parseLiveStatus(screen: String) -> LiveStatus? {
    let line = #/^[ \u{a0}]*[✻✢✳✶✽✺✹·*][ \u{a0}]+(.+?)[ \u{a0}]*\((.*)\)[ \u{a0}]*$/#
    let part = #/(\d+)\s*([hms])/#
    let tok = #/[↑↓]\s*[\d.,]+k?\s*tokens/#
    let lines = screen.split(separator: "\n", omittingEmptySubsequences: false).suffix(30)
    for l in lines.reversed() {
        guard let m = try? line.wholeMatch(in: String(l)) else { continue }
        var elapsed: TimeInterval?
        if let first = m.2.split(separator: "·").first {
            let toks = first.matches(of: part)
            let rest = first.replacing(part, with: "").trimmingCharacters(in: .whitespaces)
            if !toks.isEmpty && rest.isEmpty {
                elapsed = toks.reduce(0) { acc, t in
                    acc + Double(t.1)! * (t.2 == "h" ? 3600 : t.2 == "m" ? 60 : 1)
                }
            }
        }
        let tokens = m.2.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }.first { (try? tok.wholeMatch(in: $0)) != nil }
        let verb = String(m.1)
        guard m.2.contains("esc to interrupt") || ((verb.hasSuffix("…") || verb.hasSuffix("...")) && (elapsed != nil || tokens != nil)) else { continue }
        return LiveStatus(text: verb, elapsed: elapsed, tokens: tokens)
    }
    return nil
}

/// Serve's `live` flag wins when present; without it, screen parsing only.
func liveStatusFor(screen: String, live: Bool?) -> LiveStatus? {
    switch live {
    case false: return nil
    case true: return parseLiveStatus(screen: screen) ?? LiveStatus(text: "Working…", elapsed: nil)
    default: return parseLiveStatus(screen: screen)
    }
}

/// Chat auto-scroll rule. Geometry alone can't tell growth from scrolling, but growth changes the content height and scrolling doesn't.
func chatScrollStep(stick: Bool, oldHeight: CGFloat, newHeight: CGFloat, contentMinY: CGFloat, viewport: CGFloat, threshold: CGFloat = 20) -> (stick: Bool, scrollToBottom: Bool, newContent: Bool) {
    if abs(newHeight - oldHeight) > 0.5 {
        return (stick, stick, !stick && newHeight > oldHeight)
    }
    return ((contentMinY + newHeight) - viewport <= threshold, false, false)
}

func formatElapsed(_ seconds: TimeInterval) -> String {
    let t = max(0, Int(seconds))
    let h = t / 3600, m = t % 3600 / 60, s = t % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

enum CapsuleState: Equatable { case connecting, offline, reconnecting, stopped, needsYou, running, idle }

func capsuleState(hasLoaded: Bool, offline: Bool, chatRunning: Bool, needsAttention: Bool, working: Bool, reconnecting: Bool = false) -> CapsuleState {
    if !hasLoaded { return .connecting }
    if offline { return .offline }
    if reconnecting { return .reconnecting }
    if !chatRunning { return .stopped }
    if needsAttention { return .needsYou }
    return working ? .running : .idle
}

func liveRunCount(_ runs: [OrchestratorRun]) -> Int {
    runs.filter { ["running", "waiting", "stuck"].contains($0.state ?? "") }.count
}

/// A usage window whose reset time has passed is stale: drop its figures (shown as unknown) until serve reports the new one.
func liveUsage(_ u: OrchestratorUsage?, now: Date = Date()) -> OrchestratorUsage? {
    guard let u else { return nil }
    func live(_ w: UsageWindow?) -> UsageWindow? {
        guard let w, let r = w.resetsDate, r <= now else { return w }
        return UsageWindow(usedPercentage: nil, resetsAt: nil)
    }
    return OrchestratorUsage(fiveHour: live(u.fiveHour), sevenDay: live(u.sevenDay))
}

/// 5h window used as 0...1, nil when unknown.
func fiveHourFraction(_ u: OrchestratorUsage?) -> Double? {
    u?.fiveHour?.usedPercentage.map { min(max($0 / 100, 0), 1) }
}

func usageIsHigh(_ percent: Double?) -> Bool { (percent ?? 0) >= 80 }

/// Chat session context as last reported by serve: percent of the window, with tokens/window when sent.
struct ContextReading: Equatable {
    let percent: Int
    let tokens: Int?
    let window: Int?
    let at: Date
}

/// nil when serve sent nothing usable. percent falls back to tokens/window; a negative percent is "unknown".
func contextReading(_ c: ChatContext?, at: Date) -> ContextReading? {
    guard let c else { return nil }
    var p = c.percent.flatMap { $0 >= 0 ? $0 : nil }
    if p == nil, let t = c.tokens, let w = c.window, t >= 0, w > 0 { p = Int((Double(t) / Double(w) * 100).rounded()) }
    return p.map { ContextReading(percent: $0, tokens: c.tokens, window: c.window, at: at) }
}

/// "152k / 1M"; nil unless both are known.
func contextTokensLabel(tokens: Int?, window: Int?) -> String? {
    guard let t = tokens, let w = window else { return nil }
    func k(_ n: Int) -> String {
        if n >= 1_000_000 { let m = Double(n) / 1_000_000; return (m == m.rounded() ? String(Int(m)) : String(format: "%.1f", m)) + "M" }
        if n >= 1000 { return "\(Int((Double(n) / 1000).rounded()))k" }
        return "\(n)"
    }
    return "\(k(t)) / \(k(w))"
}

// MARK: - Approvals (Phase 9)

enum ApprovalAnswer: Equatable { case send(String), openCard, skip }

/// Allow/Deny gate: only act when the approval is still the pending one and a real prompt is on screen.
/// Allow sends "1" only when option 1 is a plain "Yes"; anything else goes to the card.
func approvalAnswer(allow: Bool, pendingId: String?, answeringId: String, options: [PromptOption]) -> ApprovalAnswer {
    guard pendingId == answeringId, !options.isEmpty else { return .skip }
    guard allow else { return .send("Escape") }
    let plain = options.first { $0.number == 1 }.map { $0.label.trimmingCharacters(in: .whitespaces).lowercased() == "yes" } ?? false
    return plain ? .send("1") : .openCard
}

/// Hotkeys exist only while the user can actually see the approval: the closed-notch drop-down,
/// or the open notch on the Orchestrator tab (where the prompt card is).
func approvalVisibleToUser(pending: Bool, notchClosed: Bool, hideOnClosed: Bool, orchestratorTab: Bool) -> Bool {
    pending && (notchClosed ? !hideOnClosed : orchestratorTab)
}

/// KeyboardShortcuts rejects Option-only combos for sandboxed apps on macOS 15.0/15.1 only.
func approvalNeedsCtrlFallback(major: Int, minor: Int) -> Bool { major == 15 && minor <= 1 }

func approvalKeyLabels(ctrl: Bool) -> (allow: String, deny: String) {
    ctrl ? (allow: "⌃⌥⏎", deny: "⌃⌥⎋") : (allow: "⌥⏎", deny: "⌥⎋")
}

/// Hides the approval we just answered for the ignore window.
func visibleApproval(_ incoming: OrchestratorApproval?, ignoredId: String?, until: Date, now: Date) -> OrchestratorApproval? {
    guard let a = incoming else { return nil }
    return a.id == ignoredId && now < until ? nil : a
}

/// A poll that began at `startedAt` may set the approval only if nothing (chat or SSE approval event) applied since.
/// Stream events pass nil: always fresh.
func approvalApplyIsFresh(startedAt: Int?, current: Int) -> Bool { startedAt == nil || startedAt == current }

/// One display line: whitespace runs collapsed, 300 chars max; falls back to the description.
func approvalCommandLine(_ a: OrchestratorApproval) -> String {
    func clean(_ s: String?) -> String {
        String((s ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(300))
    }
    let c = clean(a.command)
    return c.isEmpty ? clean(a.description) : c
}

// MARK: - Readable approvals (quick hm7)

func approvalIsQuestion(_ a: OrchestratorApproval?) -> Bool { a?.tool == "AskUserQuestion" }

struct ApprovalSummary: Equatable { var caption: String?; var lines: [String]; var mono: Bool }

/// Drop-down text: Bash = description + command; file tools = verb + path; others = "key: value" lines.
func approvalSummary(_ a: OrchestratorApproval) -> ApprovalSummary {
    func clean(_ s: String?) -> String {
        String((s ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(200))
    }
    let cmd = clean(a.command), desc = clean(a.description)
    let verbs = ["Read": "Read file", "Edit": "Edit file", "Write": "Write file", "MultiEdit": "Edit file", "NotebookEdit": "Edit notebook"]
    if a.tool == "Bash" || cmd.isEmpty {
        return ApprovalSummary(caption: cmd.isEmpty ? nil : (desc.isEmpty ? nil : desc), lines: [cmd.isEmpty ? desc : cmd], mono: true)
    }
    if let v = a.tool.flatMap({ verbs[$0] }) {
        return ApprovalSummary(caption: desc.isEmpty ? v : desc, lines: [cmd], mono: true)
    }
    var pairs: [(String, String)] = []
    let raw = a.command ?? ""
    if raw.hasPrefix("{") {
        if let o = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] {
            for (k, v) in o {
                if let s = v as? String { pairs.append((k, s)); continue }
                let d = try? JSONSerialization.data(withJSONObject: v, options: [.sortedKeys, .fragmentsAllowed])
                pairs.append((k, d.flatMap { String(data: $0, encoding: .utf8) } ?? ""))
            }
        } else {
            // Truncated JSON (serve cuts at 300 chars): pull out what is readable.
            let re = try! NSRegularExpression(pattern: #""([^"\\]+)"\s*:\s*(?:"((?:[^"\\]|\\.)*)("?)|([^,}\s][^,}]*))"#)
            let ns = raw as NSString
            for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
                let key = ns.substring(with: m.range(at: 1))
                if m.range(at: 2).location != NSNotFound {
                    let v = ns.substring(with: m.range(at: 2)).replacingOccurrences(of: "\\\"", with: "\"")
                    pairs.append((key, m.range(at: 3).length == 0 ? v + "…" : v))
                } else {
                    pairs.append((key, ns.substring(with: m.range(at: 4))))
                }
            }
        }
    }
    guard !pairs.isEmpty else { return ApprovalSummary(caption: desc.isEmpty ? nil : desc, lines: [cmd], mono: true) }
    var lines = pairs.sorted { $0.0 < $1.0 }.map { clean("\($0.0): \($0.1)") }
    if lines.count > 4 { let n = lines.count - 4; lines = Array(lines.prefix(4)) + ["+\(n) more"] }
    return ApprovalSummary(caption: desc.isEmpty ? nil : desc, lines: lines, mono: false)
}

/// Card region height at the open notch with no fit asked (measured by run.sh --cardfit, which fails when it drifts).
let promptCardBase: CGFloat = 136

/// Extra notch height a prompt card needs so `need` (its content plus its fixed chrome) shows without scrolling.
func promptFitExtra(need: CGFloat, base: CGFloat = promptCardBase) -> CGFloat { max(0, (need - base).rounded()) }

/// Question sheet region at the expanded level with no fit asked: the expanded notch less the chrome above and below the
/// column (measured by run.sh --cardfit, like promptCardBase).
let promptSheetExpandedChrome: CGFloat = 60
func promptSheetExpandedBase(screen: CGSize) -> CGFloat { expandedSize(screen: screen).height - promptSheetExpandedChrome }

/// Tallest notch a prompt card may ask for: most of the screen below the menu bar (the card scrolls past this).
func promptCardMaxHeight(screen: CGSize) -> CGFloat {
    max(expandedSize(screen: screen).height, screen.height - 80)
}

/// Offline (full-screen, last data dropped) only before anything ever loaded, or after sustained failure:
/// one slow or failed request leaves the last good data on screen.
func goesOffline(everLoaded: Bool, failures: Int, failingFor: TimeInterval) -> Bool {
    !everLoaded || failures >= 3 && failingFor >= 30
}

/// Closing one display's notch while `othersOpen` other notches are open must leave the shared tab / Orchestrator state alone.
func closeKeepsSharedState(othersOpen: Int) -> Bool { othersOpen > 0 }

/// Back from expanded to open: the shape shrinks under the pointer, so the hover-exit (and the keep-open release) it causes
/// must not close the notch. The hold lasts the spring plus the deferred window shrink, or until the next hover-enter.
let expandBackHoldSeconds: TimeInterval = 1.2
func holdsOpen(until: TimeInterval?, now: TimeInterval) -> Bool { until.map { now < $0 } ?? false }
