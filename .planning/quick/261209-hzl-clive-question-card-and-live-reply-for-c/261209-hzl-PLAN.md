---
phase: quick-261209-hzl
plan: 01
type: execute
wave: 1
depends_on: []
files_modified:
  - boringNotch/Orchestrator/OrchestratorModels.swift
  - boringNotch/Orchestrator/OrchestratorPromptParse.swift
  - boringNotch/Orchestrator/OrchestratorPromptCard.swift
  - boringNotch/Orchestrator/OrchestratorManager.swift
  - boringNotch/Orchestrator/OrchestratorTranscript.swift
  - boringNotch/Orchestrator/Tests/main.swift
  - boringNotch/Orchestrator/Tests/QuickHzlTests.swift
  - boringNotch/Orchestrator/Tests/fixtures/
  - boringNotch/Orchestrator/Tests/QuickFliTests.swift
  - boringNotch/Orchestrator/Tests/Phase6Tests.swift
  - boringNotch/Orchestrator/Tests/QuickPugTests.swift
  - boringNotch/Orchestrator/Tests/QuickReviewTests.swift
  - boringNotch/Orchestrator/Tests/QuickDotTests.swift
  - boringNotch/Orchestrator/Tests/QuickChromeTests.swift
  - boringNotch/Orchestrator/Tests/QuickR8wTests.swift
autonomous: true
requirements: [QUICK-261209-hzl]

must_haves:
  truths:
    - "With Claude Code 2.1.340, an AskUserQuestion dialog shows Clive's question card: header, question text, options with descriptions, multi-select boxes, and a 'Type something else' field, all built from serve's approval.questions (or the pending AskUserQuestion block's questions)"
    - "Card stays the same card while the 'auto-continue in Ns' countdown ticks; it does not flicker or re-identify"
    - "Pressing an option on the card sends the same keys Claude Code expects in 2.1.340 (verified against a real probe)"
    - "No code depends on 'esc to interrupt', 'Review your answers', 'Ready to submit your answers?', 'Chat about this' or the lowercase 'esc to cancel' footer any more"
    - "'Working' for the live reply comes from serve's live flag (chatLive), not screen text"
    - "The live reply row shows no '▎' quote bars and no box-drawn table lines, and disappears once the turn's prose block is in the transcript"
    - "Music player untouched; unit harness prints OK; Release build succeeds"
  artifacts:
    - path: "boringNotch/Orchestrator/OrchestratorPromptParse.swift"
      provides: "detectPromptCard(screen:questions:) building question cards from serve data"
      contains: "questions: [AskQuestion]?"
    - path: "boringNotch/Orchestrator/OrchestratorModels.swift"
      provides: "OrchestratorApproval.questions decoded lossily"
      contains: "questions"
    - path: "boringNotch/Orchestrator/Tests/QuickHzlTests.swift"
      provides: "2.1.340 card + live-reply tests on placeholder fixtures"
  key_links:
    - from: "OrchestratorManager.applyChat"
      to: "detectPromptCard(screen:questions:)"
      via: "approval.questions ?? pending AskUserQuestion block questions"
      pattern: "detectPromptCard\\(screen: s, questions:"
    - from: "OrchestratorManager.updateLiveReply"
      to: "chatLive"
      via: "working = chatLive ?? (liveStatus != nil)"
      pattern: "chatLive \\?\\? \\(liveStatus != nil\\)"
---

<objective>
Make Clive's question card and live reply row work with Claude Code 2.1.340 by reading serve's structured data (approval.questions, pending question block, `live`) instead of screen strings that 2.1.340 removed. Screen text is kept only for the cursor position, checkbox ticks and which question is on screen.

Purpose: the card and the live row are broken on the installed Claude Code (2.1.340). Delete the obsolete scraping, don't layer on it.
Output: rewritten detectPromptCard question path, screenBusy removed, live row cleanup, new placeholder fixtures + QuickHzlTests, Release build.
</objective>

<execution_context>
@$HOME/.claude/get-shit-done/workflows/execute-plan.md
@$HOME/.claude/get-shit-done/templates/summary.md
</execution_context>

<context>
@./CLAUDE.md
@.planning/STATE.md
@boringNotch/Orchestrator/OrchestratorPromptParse.swift
@boringNotch/Orchestrator/OrchestratorTranscript.swift (lines 196-412: screenLeadIn, screenLines, rejoinElement, screenBusy, inputBoxTop, liveEndDue, screenLiveReply, nextLiveReply)
@boringNotch/Orchestrator/OrchestratorManager.swift (lines 60-95 approval, 414-476 applyChat/updateLiveReply)

HARD RULES (from the brief, non-negotiable):
- Stay on the current branch; don't create or switch GSD phase/milestone branches. Never push. Do not install or launch the app.
- No new dependencies. Don't touch music code. Keep the diff small; delete obsolete scraping.
- Repo is PUBLIC: no business data anywhere (no store, order, product, customer, staff or real project names) in code, tests, fixtures, comments or commit messages. Fixtures use placeholders only (apple/banana/Red/Blue style, as existing fixtures do).
- Server reference is READ ONLY: /Users/mitch/Documents/Claude/orchestrator/orch.js (commit 105e456: askQuestions ~L702, approvals ~L859-950, chatLive L828, promptShown L830). Never edit anything there; never require()/run it; never copy real content from it. Never touch the `orchestrator` tmux session and never POST to 127.0.0.1:4777.

Serve facts (from 105e456):
- GET /api/chat and SSE `chat` carry `live` (already decoded as ChatResponse.live -> manager.chatLive).
- `approval` for tool AskUserQuestion now has `questions: [{header, question, multiSelect, options:[{label, description}]}]` — same shape as AskQuestion in OrchestratorAsk.swift (description "" when absent). Other tools have no `questions` key.
- serve keeps a question approval while the input box is missing ("2.1.340's question dialog has no '❯ 1.' row").
- Chat prose tables are flattened by serve to "**a · b**" + "- x · y" lines.
- 2.1.340 screen changes: no 'esc to interrupt', no 'Review your answers', no 'Chat about this', no lowercase 'esc to cancel'; 'Type something.' -> 'Type something else'; new 'auto-continue in Ns · any key to stay' countdown; quotes drawn with '▎'; tables drawn as box grids.

<interfaces>
From OrchestratorAsk.swift (reuse, do not duplicate):
  struct AskOption: Decodable, Equatable { let label: String?; let description: String? }
  struct AskQuestion: Decodable, Equatable { let header: String?; let question: String?; let multiSelect: Bool?; let options: [AskOption]? }
  struct LossyAsk<T: Decodable>: Decodable { let value: T? }
From OrchestratorTranscript.swift: ChatBlock has `questions: [AskQuestion]?`, `answers: [AskAnswer]?` (answers nil = waiting), `kind`, `name`.
From OrchestratorPromptParse.swift: PromptCard, PromptCardOption (Role: normal, deny, freeText, chat), PromptTab, scanPrompt (private), detectPrompt(screen:), detectPromptCard(screen:), freeTextFocused, hidesOnAnswer, tabKeys, promptIdentity, briefBlocks (elsewhere, used for questionBlocks).
From OrchestratorManager.swift: rawApproval, approval, chatLive, liveStatus, updateLiveReply(), applyChat(_:).

Unit harness (verified working at plan time, prints OK):
  cd /Users/mitch/Documents/Claude/orchestrator/worktrees/clive-261209025659-593a && mkdir -p build && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -o build/orch-test boringNotch/Orchestrator/{OrchestratorModels,OrchestratorPure,OrchestratorTranscript,OrchestratorPromptParse,OrchestratorRunsPure,OrchestratorStream,OrchestratorComposerInput,OrchestratorAsk,OrchestratorKeyQueue,OrchestratorBackgroundModel}.swift boringNotch/Orchestrator/Tests/*.swift && ./build/orch-test | tail -1 | grep -x OK
Release build (as earlier quick tasks):
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release -derivedDataPath ./build CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ORCH_NO_SPARKLE' build > build/release-build.log 2>&1; grep -q "BUILD SUCCEEDED" build/release-build.log
</interfaces>
</context>

<tasks>

<task type="auto">
  <name>Task 1: Capture real 2.1.340 screens (placeholders) and decode approval.questions</name>
  <files>boringNotch/Orchestrator/Tests/fixtures/c340-*.txt, boringNotch/Orchestrator/OrchestratorModels.swift</files>
  <action>
Probe first; the real 2.1.340 layout decides the parser shape (serve says the question dialog has no "❯ 1." row, so the cursor glyph and maybe option numbering changed). Method used by earlier quick tasks (fli, jzd, frv): a throwaway interactive `claude` (model haiku) in a fresh temp dir on a PRIVATE tmux socket (`tmux -L hzl`, pane about 120x50), never the `orchestrator` session. Dismiss the trust-folder prompt with Down/Enter (a digit can exit it). Ask it to call AskUserQuestion with placeholder content only (e.g. one single-select "Pick a colour" Red/Blue with descriptions; then a 2-question call: single-select fruit apple/banana/cherry + multi-select "Which sizes" small/medium/large). Capture with `tmux -L hzl capture-pane -p -J` (same flags serve uses for `screen`) into Tests/fixtures/c340-*.txt:
  c340-q1.txt (single question, cursor on option 1), c340-q1-down.txt (after Down: cursor on option 2), c340-freetext.txt (cursor on the "Type something else" row), c340-multi-1.txt (2-question dialog, first question), c340-multi-tab2.txt (after Tab: second, multi-select, one box ticked), c340-submit.txt (the submit/review step after the last question, whatever 2.1.340 draws), c340-countdown.txt (any frame showing "auto-continue in Ns · any key to stay"; if it never appears, write the frame by hand from c340-q1 adding that one footer line and say so in a comment at the top of QuickHzlTests), c340-permission.txt (a Bash permission dialog for a harmless placeholder command such as `ls /tmp`), c340-stream.txt (input box up, a reply that contains a "> quoted line" and a 2x2 markdown table, i.e. '▎' and box-grid lines), c340-idle.txt (same reply finished, input box back).
While probing, note in a header comment for QuickHzlTests (like QuickPugTests does): the cursor marker on option rows (glyph, or "colour only" if `-J` text shows none), whether options are still numbered "N.", which keys answer (digit, Enter on highlighted, Tab/BTab between questions, any key stops the countdown), the submit-step options, and whether the spinner line serve's chatLive regex expects (`^\s*[^\w\s]\s+\S+…\s+\((\d+[hms]|...)`) is present on every streaming frame. Replace any non-placeholder text that slips in (paths: use /tmp/... ; the session title line, cwd, user name, model banner lines) with placeholders before saving. Kill the hzl tmux server and delete the temp dir afterwards; verify `tmux ls` still lists `orchestrator` untouched.
Then in OrchestratorModels.swift add `let questions: [AskQuestion]?` to OrchestratorApproval: CodingKeys gets `questions`, decoded lossily like AskQuestion.options (`(try? c.decodeIfPresent([LossyAsk<AskQuestion>].self, forKey: .questions))?.compactMap(\.value)`), memberwise init gains `questions: [AskQuestion]? = nil` so existing callers compile unchanged.
  </action>
  <verify>
    <automated>cd /Users/mitch/Documents/Claude/orchestrator/worktrees/clive-261209025659-593a && ls boringNotch/Orchestrator/Tests/fixtures/c340-q1.txt boringNotch/Orchestrator/Tests/fixtures/c340-multi-tab2.txt boringNotch/Orchestrator/Tests/fixtures/c340-stream.txt && grep -n "questions" boringNotch/Orchestrator/OrchestratorModels.swift && ! tmux -L hzl ls 2>/dev/null && tmux ls | grep -q '^orchestrator'</automated>
  </verify>
  <done>Fixtures from a real 2.1.340 session exist with placeholder content only; probe session gone; OrchestratorApproval decodes `questions` (absent -> nil) and the harness still compiles.</done>
</task>

<task type="auto" tdd="true">
  <name>Task 2: Question card from serve's questions; screen only for cursor, ticks, current question</name>
  <files>boringNotch/Orchestrator/OrchestratorPromptParse.swift, boringNotch/Orchestrator/OrchestratorPromptCard.swift, boringNotch/Orchestrator/OrchestratorManager.swift, boringNotch/Orchestrator/Tests/QuickHzlTests.swift, boringNotch/Orchestrator/Tests/main.swift, existing Tests/*.swift that assert removed behaviour</files>
  <behavior>
    - detectPromptCard(screen: c340-q1, questions: [placeholder q]) -> kind .question, question/header from the JSON, items = JSON options (label, detail = description, nil when "") + a freeText row "Type something else" numbered options.count+1, highlighted = 1; same with c340-q1-down -> highlighted 2; promptIdentity equal for both.
    - c340-countdown gives a card equal to c340-q1's (countdown line is chrome: not question text, not an option detail, not identity).
    - c340-freetext -> freeTextFocused(card, number: freeText row) == true.
    - 2-question JSON + c340-multi-1 -> currentTab 0, progress "1 of 2", tabs = headers + Submit; + c340-multi-tab2 -> currentTab 1, multiSelect, checked reflects the ticked box, header = second header.
    - c340-submit with the 2-question JSON -> review step card (items = the screen's submit-step options; review = true; currentTab = last), hidesOnAnswer still right.
    - c340-permission with questions nil -> permission card (title/question/deny pill) as before, without needing any footer string.
    - The c340 input-box screens (c340-stream, c340-idle) -> nil card and detectPrompt empty, with or without questions.
    - Old-layout fixture tests: kept where they still describe valid behaviour (pass questions decoded from a placeholder JSON); assertions on the .chat role, "Chat about this", "Review your answers"/"Ready to submit" headings and footer-only rejections are deleted with their fixtures if nothing else uses them.
  </behavior>
  <action>
Rewrite the question path of detectPromptCard, signature `detectPromptCard(screen: String, questions: [AskQuestion]? = nil) -> PromptCard?`, and simplify scanPrompt:
- Dialog gate: replace the footer test (the "esc to cancel" join, "Ready to submit your answers?", "Review your answers") with "no input box on screen": a numbered option run near the bottom AND inputBoxTop(screenLines(screen)) == nil (make inputBoxTop in OrchestratorTranscript.swift non-private and reuse it; don't write a second one). Adjust the option-row regex to the cursor marker seen in Task 1 (keep ❯ if it is still used anywhere; if 2.1.340 shows no textual cursor, highlighted stays nil and keyboard Up/Down starts from the first option via moveHighlight, add a `ponytail:` comment naming that ceiling). If options are no longer numbered on screen, numbers come from the JSON order (1-based) and scanPrompt only finds the dialog region; record which keys answered in Task 1 and send those.
- With non-empty `questions`: the card is built from them. Current question = the question whose text (first line) or first option label appears in the dialog region of the screen; none matching with more than one question = the submit step (review = true, items from the screen's numbered run, currentTab = tabs.count-1, question "Submit answers" style text from the screen if any, else nil). tabs = headers (+ "Submit" when count > 1), done flags from the chip row if 2.1.340 still draws ☐☒✔✓ chips, else false. header/progress/multiSelect/question/questionBlocks (briefBlocks over the question's lines) from the JSON; items = options + the free-text row; `checked` from screen "[✔]"/"[ ]" by row number on multi-select; highlighted from the screen cursor. The card's `options` mirror items (labels without checkbox glyphs, as today) so promptIdentity ignores ticks and the countdown.
- Without questions: keep the existing screen permission path (title/purpose/body/deny) unchanged apart from the new gate. ponytail: a question dialog that arrives before serve's approval briefly shows as a permission-style card; serve's approval/pending block fixes it on the next poll.
- Delete: PromptCardOption.Role.chat and its "Chat about this" mapping, the footer pill for it in OrchestratorPromptCard.swift (~L770), "esc to cancel"/"enter to select" in isChrome (add the countdown line "auto-continue in" / "any key to stay" instead), the "Review your answers" heading parsing, reviewAnswers() and PromptCard.reviewAnswers plus the view branch that lists them (OrchestratorPromptCard.swift ~L675-680) if the 2.1.340 submit step has no "● question / → answer" list; keep `review` (it drives tabKeys/hidesOnAnswer). grep Snapshots/*.swift for `.chat`, `reviewAnswers`, `detectPromptCard(` and fix the callers so run.sh would still compile. Free-text role: label hasPrefix "Type something" (covers "Type something else"); update the freeTextFocused doc comment.
- Manager wiring (OrchestratorManager.applyChat ~L437): `detectPromptCard(screen: s, questions: q)` where q = (r.hasApproval ? r.approval : rawApproval)?.questions, else the questions of the last ChatBlock with name "AskUserQuestion", non-empty questions and answers == nil in OrchestratorTranscriptStore.shared.blocks; only when the approval/block is AskUserQuestion. Put that selection in a small pure func `pendingQuestions(approval:blocks:) -> [AskQuestion]?` in OrchestratorPromptParse.swift so it is tested.
- Tests: new Tests/QuickHzlTests.swift with `runQuickHzlTests()` covering every <behavior> bullet plus pendingQuestions (approval wins; falls back to the unanswered block; answered block -> nil; non-Ask approval -> nil), placeholders decoded from a JSON literal; call it from main.swift before print("OK"). Update/delete old assertions listed in <behavior>; keep every other existing test passing.
  </action>
  <verify>
    <automated>cd /Users/mitch/Documents/Claude/orchestrator/worktrees/clive-261209025659-593a && mkdir -p build && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -o build/orch-test boringNotch/Orchestrator/{OrchestratorModels,OrchestratorPure,OrchestratorTranscript,OrchestratorPromptParse,OrchestratorRunsPure,OrchestratorStream,OrchestratorComposerInput,OrchestratorAsk,OrchestratorKeyQueue,OrchestratorBackgroundModel}.swift boringNotch/Orchestrator/Tests/*.swift && ./build/orch-test | tail -1 | grep -x OK && ! grep -nE 'Chat about this|Review your answers|Ready to submit|esc to cancel|\.chat\b.*role|role.*\.chat\b' boringNotch/Orchestrator/OrchestratorPromptParse.swift boringNotch/Orchestrator/OrchestratorPromptCard.swift</automated>
  </verify>
  <done>Question cards come from serve's questions on 2.1.340 fixtures; permission cards still parse; removed strings and the .chat role are gone from source; harness prints OK.</done>
</task>

<task type="auto" tdd="true">
  <name>Task 3: Live reply on serve's live flag, '▎' and table lines stripped, row drops when the reply lands; Release build</name>
  <files>boringNotch/Orchestrator/OrchestratorTranscript.swift, boringNotch/Orchestrator/OrchestratorManager.swift, boringNotch/Orchestrator/Tests/QuickHzlTests.swift, boringNotch/Orchestrator/Tests/QuickFliTests.swift</files>
  <behavior>
    - screenLiveReply(c340-stream) text contains the quoted line without '▎' and no line made of box-drawing characters (no ┌ ┬ ┐ │ ├ ┼ ┤ └ ┴ ┘ ─ in the result); paragraphs before and after the table survive.
    - nextLiveReply(previous: row, screen: c340-idle, blocks: [user, prose(reply)], working: false) == nil (transcript reply arrived, turn not live); with working: true and the same blocks the row is not dropped by this rule.
    - nextLiveReply with blocks whose last block after the user message is a tool (reply not in yet) and working false keeps the row (no text lost).
    - screenBusy no longer exists (compile proves it); QuickFliTests' replay uses `working` from a live flag argument instead.
  </behavior>
  <action>
- Per brief item 2: delete screenBusy (OrchestratorTranscript.swift ~L286-291). In OrchestratorManager.updateLiveReply and the liveEnd grace re-check, working = `chatLive ?? (liveStatus != nil)` (drop both `|| screenBusy(...)`). If Task 1 found the spinner line missing on streaming frames, say so in the summary (serve's chatLive then needs fixing on the serve side; do not add screen scraping back here).
- Per brief item 3, in rejoinElement (one place, used by both screenLeadIn and screenLiveReply): skip any line whose first non-space scalar is in U+2500...U+257F (box-drawn table rows, borders, separators) and strip a leading "▎" (plus one following space) from the body. Don't alter inputBoxTop's "───" rule detection (it runs on screenLines before rejoin).
- Drop on arrival: in nextLiveReply, when `!working && !cardUp`, return nil if the transcript's newest block after the last user block is a prose block (the turn's reply is in; proseHeld can't match a reply whose table/quote rendering differs). Clear liveIgnored behaviour stays as is.
- QuickFliTests: replace screenBusy uses with a `working` taken from parseLiveStatus || a per-frame live Bool the test supplies (true for the streaming frames), keeping the "row survives until the question" assertion; delete the screenBusy-only preconditions.
- Add the <behavior> cases to runQuickHzlTests().
- Then run the harness and the Release build. Do not install/launch the app; don't run the snapshot harness against the live serve.
  </action>
  <verify>
    <automated>cd /Users/mitch/Documents/Claude/orchestrator/worktrees/clive-261209025659-593a && ! grep -rn "screenBusy\|esc to interrupt" boringNotch/Orchestrator --include=*.swift | grep -v "^.*//" && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun swiftc -o build/orch-test boringNotch/Orchestrator/{OrchestratorModels,OrchestratorPure,OrchestratorTranscript,OrchestratorPromptParse,OrchestratorRunsPure,OrchestratorStream,OrchestratorComposerInput,OrchestratorAsk,OrchestratorKeyQueue,OrchestratorBackgroundModel}.swift boringNotch/Orchestrator/Tests/*.swift && ./build/orch-test | tail -1 | grep -x OK && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project boringNotch.xcodeproj -scheme boringNotch -configuration Release -derivedDataPath ./build CODE_SIGN_IDENTITY=- ENABLE_HARDENED_RUNTIME=NO 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) ORCH_NO_SPARKLE' build > build/release-build.log 2>&1; grep -q "BUILD SUCCEEDED" build/release-build.log</automated>
  </verify>
  <done>screenBusy gone, working comes from serve's live flag; live row text has no '▎' or grid lines and drops once the transcript's reply arrives; harness OK; Release BUILD SUCCEEDED.</done>
</task>

</tasks>

<threat_model>
## Trust Boundaries

| Boundary | Description |
|----------|-------------|
| serve -> Clive | JSON (approval.questions, blocks, screen) from the local orchestrator; treated as untrusted text |
| repo -> public | fixtures, tests and commit text are published |

## STRIDE Threat Register

| Threat ID | Category | Component | Disposition | Mitigation Plan |
|-----------|----------|-----------|-------------|-----------------|
| T-hzl-01 | Tampering | OrchestratorApproval.questions decode | mitigate | Lossy decode (LossyAsk), every field optional; a malformed question drops out instead of failing the chat payload |
| T-hzl-02 | Information disclosure | Tests/fixtures/c340-*.txt, test JSON, commit messages | mitigate | Probe with placeholder prompts in a temp dir on a private tmux socket; scrub paths/titles/banners to placeholders before saving; never copy from orch.js tests or real transcripts |
| T-hzl-03 | Denial of service | Probe session | mitigate | Private socket `-L hzl` only, never the `orchestrator` session, no POSTs to 4777; kill server and temp dir after; verify `orchestrator` still listed |
| T-hzl-04 | Spoofing | Question text rendered on the card | accept | Rendered via existing briefBlocks/inline-markdown path (links already stripped, T-05-01/02) |
</threat_model>

<verification>
- Harness prints OK (command in Task 3 verify).
- Release BUILD SUCCEEDED.
- `git diff --stat` touches only boringNotch/Orchestrator/** (no music, ContentView, or project file changes unless a new test file needs none — tests are compiled by swiftc, not the Xcode target).
- `git grep -nE "screenBusy|Chat about this|Review your answers|esc to interrupt" -- boringNotch/Orchestrator/*.swift` returns nothing.
</verification>

<success_criteria>
- Question card built from serve's questions on real 2.1.340 screens (single, multi-question, multi-select, free text, countdown, submit step); permission card still works.
- Live row: serve's live flag, no '▎'/grid lines, gone once the transcript reply lands.
- SUMMARY lists what changed and a by-hand check with one real question dialog: (1) ask the orchestrator something that makes Claude call AskUserQuestion with 2 questions (one multi-select); (2) card shows header, "1 of 2", options with descriptions, "Something else…" field; (3) Up/Down moves the highlight in step with the terminal; (4) a digit picks, Tab-equivalent moves to question 2, ticks show; (5) countdown ticking does not flicker the card; (6) submit step answers and the card closes; (7) a reply with a quote and a table streams without '▎'/grid lines and the live row is replaced by the transcript block. Also list the Task 1 key/cursor observations.
</success_criteria>

<output>
Create `.planning/quick/261209-hzl-clive-question-card-and-live-reply-for-c/261209-hzl-SUMMARY.md` when done
</output>
