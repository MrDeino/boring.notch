import AppKit

@MainActor
final class OrchestratorManager: ObservableObject {
    static let shared = OrchestratorManager()
    #if ORCH_SNAPSHOT
    static let baseURL = URL(string: ProcessInfo.processInfo.environment["ORCH_BASE"] ?? "http://127.0.0.1:4777")! // mock-server tests only
    #else
    static let baseURL = URL(string: "http://127.0.0.1:4777")!
    #endif

    @Published private(set) var offline = false
    /// A request failed, but not for long enough to call it offline (goesOffline): the last good chat, runs and card stay up.
    @Published private(set) var reconnecting = false
    /// The data on screen may be out of date: don't treat it as proof an answer landed.
    var stale: Bool { offline || reconnecting }
    private var failures = 0
    private var failingSince: Date?
    private var everLoaded = false
    /// The last POST never reached serve (connection refused): nothing was typed, so sending it again is safe.
    private(set) var lastPostUnreached = false
    @Published private(set) var chatRunning = false
    @Published private(set) var screen = ""
    @Published private(set) var runs: [OrchestratorRun] = []
    @Published private(set) var usage: OrchestratorUsage?
    /// serve's `deploys`; empty on an old serve.
    @Published private(set) var deploys: [Deploy] = []
    /// serve's background agents and monitors of the running chat; empty on an old serve.
    @Published private(set) var bgTasks: [BgTask] = []
    @Published private(set) var promptOptions: [PromptOption] = []
    /// A run is waiting or the chat shows a prompt. Deliberately independent of music/tab/notch state.
    var needsAttention: Bool { runs.contains { $0.state == "waiting" } || !promptOptions.isEmpty }
    /// False until the first response or error, so the view doesn't flash "offline".
    @Published private(set) var hasLoaded = false
    // Phase 4
    /// Chat | Runs segment state.
    @Published var showRunsBoard = false
    @Published var statusMenuOpen = false
    /// Notes drop-down; mutually exclusive with the status menu.
    @Published var notesOpen = false
    @Published private(set) var prompt: PromptCard? = nil
    @Published private(set) var liveStatus: LiveStatus? = nil
    @Published private(set) var chatLive: Bool? = nil
    /// Quick e1d: the reply being written, read off the screen until its transcript block arrives.
    @Published private(set) var liveReply: String? = nil
    private var liveIgnored: Set<String> = []
    private var liveIgnoredTurn: String?
    private var liveEnd: Task<Void, Never>?
    // Phase 8
    /// serve's context.percent while the chat runs; nil on old serve.
    @Published private(set) var contextPercent: Int? = nil
    /// Last context serve reported; kept while idle/offline so the usage menu can show it "as of" its time.
    @Published private(set) var lastContext: ContextReading? = nil
    /// True while the SSE stream is healthy; polling and the notch-open refresh stand down.
    @Published private(set) var streaming = false
    private var streamTask: Task<Void, Never>?
    private var lastStreamLine = Date.distantPast
    private func makeStreamSession() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 45
        c.timeoutIntervalForResource = .greatestFiniteMagnitude
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }
    // Phase 9
    /// Pending tool approval from serve (hook-driven), minus the one we just answered. Never inferred from screen text.
    @Published private(set) var approval: OrchestratorApproval? = nil
    private var rawApproval: OrchestratorApproval?
    private var ignoredApprovalId: String?
    private var ignoredUntil = Date.distantPast

    func applyApproval(_ a: OrchestratorApproval?) {
        rawApproval = a
        recomputeApproval()
    }

    /// The card for screen `s`, a question's built from serve's data.
    private func promptCard(screen s: String) -> PromptCard? {
        detectPromptCard(screen: s, questions: pendingQuestions(approval: rawApproval, blocks: OrchestratorTranscriptStore.shared.blocks))
    }

    /// An approval event can land after its screen: rebuild the card with the questions it brought.
    private func recomputePrompt() {
        let pc = chatRunning ? promptCard(screen: screen) : nil
        if prompt != pc { prompt = pc }
    }

    private func recomputeApproval() {
        let v = chatRunning ? visibleApproval(rawApproval, ignoredId: ignoredApprovalId, until: ignoredUntil, now: Date()) : nil
        if approval != v { approval = v }
    }

    /// Re-reads the screen, then answers only if the same approval is still pending (see approvalAnswer).
    /// Hides the panel before posting so the post's own refresh cannot flash it back.
    @discardableResult
    func answerApproval(allow: Bool) async -> ApprovalAnswer {
        guard let a = approval, !sending else { return .skip }
        await refresh(fresh: true)
        let ans = approvalAnswer(allow: allow, pendingId: approval?.id, answeringId: a.id, options: promptOptions)
        guard case .send(let k) = ans else { return ans }
        ignoredApprovalId = a.id
        ignoredUntil = Date() + 3
        approval = nil
        if !(await post(.key(k))) {
            ignoredApprovalId = nil
            await refresh()
        }
        return ans
    }

    // Claude Code update (serve's `claude`; nil on old serve)
    @Published private(set) var claude: ClaudeInfo? = nil
    @Published private(set) var claudeRestart = ClaudeRestart.idle
    @Published private var restartedOnto: String? = nil
    var claudeUpdateReady: Bool { claudeUpdateBadge(claude, restartedOnto: restartedOnto) }

    func askRestart() { if claudeRestart == .idle { claudeRestart = .confirming } }
    func cancelRestart() { if claudeRestart == .confirming || claudeRestart == .busy { claudeRestart = .idle } }

    /// Confirmed restart. 409 (mid-turn) -> .busy, offering force. 200 -> .restarting until a chat payload says running.
    func restartClaude(force: Bool = false) async {
        guard !sending, claudeRestart != .restarting else { return }
        sending = true
        claudeRestart = .restarting
        let code = await postCode(.restart(force: force))
        if code == 200 { restartedOnto = claude?.installed }
        sending = false
        claudeRestart = claudeRestartPhase(afterPost: code)
        await refresh(fresh: true)
        // ponytail: fixed 30 s cap so a chat that never comes back can't strand "Restarting".
        guard claudeRestart == .restarting else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if self?.claudeRestart == .restarting { self?.claudeRestart = .idle }
        }
    }

    var capsuleStatus: CapsuleState {
        capsuleState(hasLoaded: hasLoaded, offline: offline, chatRunning: chatRunning, needsAttention: needsAttention, working: liveStatus != nil, reconnecting: reconnecting)
    }

    /// Fed by notch open/close hooks; opening triggers an immediate refresh.
    var notchOpen = false {
        didSet {
            // Typing teardown is owned by OrchestratorView (close() is blocked while typing).
            if notchOpen && !oldValue && !streaming { Task { await refresh() } }
            if notchOpen && !oldValue { OrchestratorWingsModel.shared.dismissDeployFailure() }
            if !notchOpen { OrchestratorExpand.shared.reset(); statusMenuOpen = false; notesOpen = false }
        }
    }

    @Published private(set) var wantsKeyboard = false
    @Published private(set) var sending = false
    private var typing = false

    /// The one notch panel allowed to become key (one panel per display).
    private(set) weak var keyboardWindow: NSWindow?

    /// Idempotent so begin/end can never unbalance the shared interaction count.
    func beginTyping(in window: NSWindow) {
        keyboardWindow = window
        guard !typing else { return }
        typing = true
        SharingStateManager.shared.beginInteraction()
        wantsKeyboard = true
    }

    func endTyping() {
        guard typing else { return }
        typing = false
        keyboardWindow = nil
        wantsKeyboard = false
        SharingStateManager.shared.endInteraction()
    }

    /// 200 -> refresh, true. 409 (chat not running) -> refresh, false. Anything else -> false.
    @discardableResult
    private func post(_ p: OrchestratorPost) async -> Bool {
        guard !sending else { return false }
        sending = true
        defer { sending = false }
        return await postNow(p)
    }

    /// Every POST: nil on any failure; a refused connection also counts towards offline.
    func postCode(_ p: OrchestratorPost) async -> Int? {
        do {
            lastPostUnreached = false
            return try await sendOrchestratorPost(p, base: Self.baseURL, session: session)
        } catch {
            lastPostUnreached = neverReachedServe(error)
            if lastPostUnreached { noteFailure() }
            return nil
        }
    }

    /// Returns once a GET or stream event has succeeded again (the poll loop and the stream keep trying meanwhile).
    func untilReachable() async {
        while stale && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(500)) }
    }

    private func postNow(_ p: OrchestratorPost) async -> Bool {
        let code = await postCode(p)
        if code == 200 { await refresh(fresh: true); return true }
        if code == 409 { await refresh(fresh: true) }
        return false
    }

    /// clearFirst runs inside the same `sending` window, so no other POST (a prompt answer) can land
    /// between clearing Claude's box and typing the text. Returning false from it cancels the send.
    func sendText(_ s: String, clearFirst: (() async -> Bool)? = nil) async -> Bool {
        guard !sending else { return false }
        sending = true
        defer { sending = false }
        if let clearFirst, !(await clearFirst()) { return false }
        return await postNow(.text(s))
    }
    /// Debounced: Esc-Esc opens Claude Code's rewind picker.
    func pressEscape() async {
        guard Date().timeIntervalSince(lastEscape) > 1 else { return }
        lastEscape = Date()
        await post(.key("Escape"))
    }
    private var lastEscape = Date.distantPast
    func startChat() async { await post(.start) }
    func stopChat() async { await post(.stop) }

    /// A key sequence in one `sending` window. Stops at the first non-200; true only if every key landed.
    func pressKeys(_ keys: [String]) async -> Bool {
        guard !sending else { return false }
        sending = true
        defer { sending = false }
        for k in keys {
            guard await postCode(.key(k)) == 200 else { await refresh(fresh: true); return false }
        }
        await refresh(fresh: true)
        return true
    }

    let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        // A busy serve takes seconds to answer; that is slow, not offline. A stopped serve still fails at once (refused).
        c.timeoutIntervalForRequest = 20
        c.timeoutIntervalForResource = 30
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()
    private var pollTask: Task<Void, Never>?

    private init() {}

    func start() {
        startStream()
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.streaming { try? await Task.sleep(for: .seconds(2)); continue }
                await self.refresh()
                let secs = pollInterval(notchOpen: self.notchOpen, chatRunning: self.chatRunning || self.runs.contains { $0.state == "running" } || self.deploys.contains { $0.state == "building" }, offline: self.offline,
                                    turnLive: (self.chatLive ?? (self.liveStatus != nil)) && BoringViewCoordinator.shared.currentView == .orchestrator)
                try? await Task.sleep(for: .seconds(secs))
            }
        }
    }

    // ponytail: fixed 30 s retry, no backoff.
    private func startStream() {
        guard streamTask == nil else { return }
        streamTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.runStream()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// Returns when the stream ends: 404 (old serve), error, or 20 s with no line. Polling resumes within ~2 s.
    private func runStream() async {
        // Resume after the last block we hold: the first blocks event then appends instead of replacing the chat.
        let since = OrchestratorTranscriptStore.shared.blocks.last?.id
        var comps = URLComponents(url: Self.baseURL.appendingPathComponent("api/events"), resolvingAgainstBaseURL: false)!
        if let since { comps.queryItems = [URLQueryItem(name: "since", value: since)] }
        var req = URLRequest(url: comps.url!)
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let streamSession = makeStreamSession() // per stream: invalidateAndCancel() on watchdog trip guarantees the iterator ends
        defer { streamSession.finishTasksAndInvalidate() }
        guard let (bytes, resp) = try? await streamSession.bytes(for: req), (resp as? HTTPURLResponse)?.statusCode == 200 else { return }
        lastStreamLine = Date()
        streaming = true
        defer { streaming = false }
        Task { await loadBackground() } // a slow serve must not hold up the events
        let watchdogTripped = { [weak self] in self?.streaming = false; streamSession.invalidateAndCancel() }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor [weak self] in
                var parser = SSELineParser()
                var first = true
                do {
                    for try await line in bytes.lines {
                        guard let self else { return }
                        self.lastStreamLine = Date()
                        guard let ev = parser.feed(line) else { continue }
                        switch ev {
                        case .state(let st): self.applyState(st)
                        case .chat(let r): await self.applyChat(r)
                        case .blocks(let running, let blocks, let reset):
                            // First event of a connection: blocks after `since` (appended), or everything (replaces; pending rows survive).
                            let store = OrchestratorTranscriptStore.shared
                            if first, since != nil, !reset { await store.ingestSince(running: running, blocks: blocks, base: Self.baseURL, session: self.session) }
                            else { store.ingestBlocks(running: running, blocks: blocks, reset: reset || first) }
                            first = false
                        case .deploys(let l): let list = deploysHiding(l, hidden: self.dismissing); if self.deploys != list { self.deploys = list }
                        case .deploy(let d): if !self.dismissing.contains(d.project) { self.upsertDeploy(d) }
                        case .background(let list): self.setBackground(list)
                        case .backgroundOne(let t): self.setBackground(bgUpserting(self.bgTasks, t))
                        case .approval(let a): self.applySeq += 1; self.applyApproval(a); if a != nil { self.recomputePrompt() } // joins the sequence so an older poll cannot overwrite it
                        }
                        if !self.hasLoaded { self.hasLoaded = true }
                    }
                } catch {}
            }
            group.addTask { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, streamHealthy(lastLineAt: self.lastStreamLine, now: Date()) else { watchdogTripped(); return }
                }
            }
            await group.next()
            group.cancelAll()
        }
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        let (data, resp) = try await session.data(from: Self.baseURL.appendingPathComponent(path))
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private var inFlight: Task<Void, Never>?

    /// fresh: the caller needs a screen read after this call (e.g. before acting on a prompt), so wait
    /// out a poll already in flight and fetch again. Otherwise an in-flight poll makes this a no-op.
    func refresh(fresh: Bool = false) async {
        if let t = inFlight {
            guard fresh else { return }
            await t.value
            if let t2 = inFlight, t2 != t { await t2.value; return } // started after our call: fresh enough
        }
        let t = Task { await load() }
        inFlight = t
        await t.value
        if inFlight == t { inFlight = nil }
    }

    private func load() async {
        let started = applySeq
        do {
            async let chat: ChatResponse = get("api/chat")
            async let state: StateResponse = get("api/state")
            let (r, st) = try await (chat, state)
            applyState(st)
            await applyChat(r, polledAt: started)
            if r.running == true { await loadBackground() }
        } catch {
            noteFailure()
        }
        if !hasLoaded { hasLoaded = true }
    }

    private func noteFailure() {
        failures += 1
        let since = failingSince ?? Date()
        failingSince = since
        if goesOffline(everLoaded: everLoaded, failures: failures, failingFor: Date().timeIntervalSince(since)) { applyOffline() }
        else if !reconnecting { reconnecting = true }
    }

    /// Any good response or stream event.
    private func markReachable() {
        failures = 0
        failingSince = nil
        everLoaded = true
        if reconnecting { reconnecting = false }
        if offline { offline = false }
    }

    private func setBackground(_ l: [BgTask]) { if bgTasks != l { bgTasks = l } }

    /// A 404 or an odd payload (old serve) leaves the list alone.
    private func loadBackground() async {
        guard let (data, resp) = try? await session.data(from: Self.baseURL.appendingPathComponent("api/chat/agents")),
              (resp as? HTTPURLResponse)?.statusCode == 200, let l = decodeBgTasks(data) else { return }
        setBackground(l)
    }

    /// Projects whose deploy banner was just cleared and whose POST is still out.
    private var dismissing: Set<String> = []

    /// The banner goes at once; if serve doesn't confirm (anything but 200) it comes back.
    func dismissDeploy(_ d: Deploy) async {
        dismissing.insert(d.project)
        deploys.removeAll { $0.project == d.project }
        let code = await postCode(.dismissDeploy(d.project))
        dismissing.remove(d.project)
        if code == 200 { await refresh(fresh: true) } else { deploys = deploysRestoring(d, into: deploys) }
    }

    private func upsertDeploy(_ d: Deploy) {
        var l = deploys
        if let i = l.firstIndex(where: { $0.project == d.project }) { l[i] = d } else { l.append(d) }
        if deploys != l { deploys = l }
    }

    private func applyState(_ st: StateResponse) {
        if let ds = st.deploys.map({ deploysHiding($0, hidden: dismissing) }), deploys != ds { deploys = ds } // before `offline` clears, so the wings never see a reconnect with stale deploys
        markReachable()
        let rs = st.runs ?? []
        if runs != rs { runs = rs }
        let live = liveUsage(st.usage)
        if usage != live { usage = live }
    }

    /// Reused by the SSE stream (08-02): screen/input first, then blocks, then the prompt that needs them.
    private var applySeq = 0
    private func applyChat(_ r: ChatResponse, polledAt: Int? = nil) async {
        let approvalFresh = approvalApplyIsFresh(startedAt: polledAt, current: applySeq)
        applySeq += 1
        let mine = applySeq
        markReachable()
        let running = r.running ?? false
        let cameBack = running && !chatRunning
        if chatRunning != running { chatRunning = running }
        if !running { setBackground([]) } // a new session starts clean
        if claude != r.claude { claude = r.claude }
        let cr = claudeRestartOnChat(claudeRestart, running: running, posting: sending)
        if claudeRestart != cr { claudeRestart = cr }
        if !approvalFresh { recomputeApproval() } else if r.hasApproval { applyApproval(r.approval) } else if !running { applyApproval(nil) } else { recomputeApproval() }
        let s = r.screen ?? ""
        if screen != s { screen = s }
        let cp = running ? r.context?.percent.flatMap { $0 >= 0 ? $0 : nil } : nil
        if contextPercent != cp { contextPercent = cp }
        if running, let rd = contextReading(r.context, at: Date()) {
            // keep the old time while the numbers are unchanged, so "as of" means when it last changed
            if lastContext.map({ ($0.percent, $0.tokens, $0.window) != (rd.percent, rd.tokens, rd.window) }) ?? true { lastContext = rd }
        }
        OrchestratorTranscriptStore.shared.applyScreen(r)
        let po = running ? detectPrompt(screen: s) : []
        var pc = running ? promptCard(screen: s) : nil
        // Blocks first: a new card must appear with its context (Phase 8: ingest blocks before publishing a prompt).
        // While streaming, blocks arrive as events, except a chat event with a new prompt, which fetches them first.
        let newPrompt = pc != nil && pc != prompt || !po.isEmpty && po != promptOptions
        if shouldFetchBlocks(streaming: streaming, running: running, newPrompt: newPrompt, cameBack: cameBack) {
            await OrchestratorTranscriptStore.shared.refresh(base: Self.baseURL, session: session, chatRunning: running)
            guard mine == applySeq else { return } // a newer chat payload applied while we were suspended
            if running { pc = promptCard(screen: s) } // the fetched blocks may hold the pending question
        }
        if promptOptions != po { promptOptions = po }
        if prompt != pc { prompt = pc }
        let ls = running ? liveStatusFor(screen: s, live: r.live) : nil
        if liveStatus != ls { liveStatus = ls }
        let cl = running ? r.live : nil
        if chatLive != cl { chatLive = cl }
        updateLiveReply()
    }

    /// Recomputes the live reply from the current screen and transcript (called after either changes).
    func updateLiveReply() {
        let working = chatLive ?? (liveStatus != nil)
        let blocks = OrchestratorTranscriptStore.shared.blocks
        let turn = blocks.last { $0.kind == .user }?.id
        if turn != liveIgnoredTurn { liveIgnored = []; liveIgnoredTurn = turn }
        OrchestratorTranscriptStore.shared.noteTurn(live: working || prompt != nil)
        let next = nextLiveReply(previous: liveReply, screen: screen, blocks: blocks, working: working, cardUp: prompt != nil, ignore: liveIgnored)
        // Text still arriving restarts the end-of-turn grace: serve reads `live` off the spinner, which is hidden while text streams.
        if liveReply != next { liveReply = next; liveEnd?.cancel(); liveEnd = nil }
        if !liveEndDue(working: working, hasRow: liveReply != nil, cardUp: prompt != nil, screen: screen) { liveEnd?.cancel(); liveEnd = nil }
        else if liveEnd == nil {
            // Turn over but its block never matched the screen text: drop the row after a grace.
            liveEnd = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.liveEnd = nil
                if liveEndDue(working: self.chatLive ?? (self.liveStatus != nil), hasRow: true, cardUp: self.prompt != nil, screen: self.screen) {
                    if let r = self.liveReply { self.liveIgnored.formUnion(liveKeys(r)) } // the screen still shows it: don't bring it back
                    self.liveReply = nil
                }
            }
        }
    }

    private func applyOffline() {
        if reconnecting { reconnecting = false }
        if !offline { offline = true }
        if !runs.isEmpty { runs = [] }
        if !deploys.isEmpty { deploys = [] }
        setBackground([])
        if rawApproval != nil || approval != nil { applyApproval(nil) }
        if !promptOptions.isEmpty { promptOptions = [] }
        if prompt != nil { prompt = nil }
        if liveStatus != nil { liveStatus = nil }
        if chatLive != nil { chatLive = nil }
        if liveReply != nil { liveReply = nil }
        if contextPercent != nil { contextPercent = nil }
        statusMenuOpen = false
        notesOpen = false
    }
}

#if ORCH_SNAPSHOT
extension OrchestratorManager {
    /// Snapshot harness only (Orchestrator/Snapshots): fixture responses through the real apply path.
    /// loaded false = connecting; chat nil = offline.
    func snapshotApply(loaded: Bool, chat: ChatResponse?, state: StateResponse, runsBoard: Bool = false) async {
        if hasLoaded != loaded { hasLoaded = loaded } // like the real path: an unchanged value must not publish
        if showRunsBoard != runsBoard { showRunsBoard = runsBoard }
        guard loaded else { return }
        if let chat { applyState(state); await applyChat(chat) } else { applyOffline() }
    }
    /// Send-path harness: behave as if the SSE stream is up (blocks arrive as events, not fetched per poll).
    func snapshotSetBackground(_ l: [BgTask]) { bgTasks = l }
    func snapshotSetStreaming(_ on: Bool) { streaming = on }
}
#endif
