---
quick_id: 261124-e6x
status: complete
date: 2026-11-24
---

# Quick 261124-e6x summary: chat box keeps focus after a click

**Cause.** The notch panel can become key only while a typing session is open (`canBecomeKey` reads `keyboardWindow`). A click on the chat box arrives while that gate is still shut, so AppKit hands the click to the field without keying the panel. The field takes first responder, its `onFocus` opens the session and calls `NSApp.activate` and `makeKey()`. But once a field holds first responder in a panel that refused key on that click, AppKit ignores every later `makeKey()` and activation for the panel. 600 ms later the composer's give-up check sees the panel still not key and calls `stopTyping()`: the box goes unselected and keystrokes go to the other app.

**Evidence** (snapshot harness, offscreen copy of the real notch chain, no cursor movement, synthetic text):
- Click on the composer: first responder becomes the field editor and `wantsKeyboard` goes true, but `isKeyWindow` and `NSApp.isActive` stay false through both `makeKey()` calls. At 600 ms, `stopTyping()` runs and first responder goes back to the panel. A typed key never reaches the draft.
- Same panel, no click: `beginTyping` + `makeKey()` keys it at once.
- After a click on the header (not a field): a later `makeKey()` works. After a click on the field: `makeKey()`, `makeKeyAndOrderFront`, `orderFrontRegardless` + `makeKey`, `makeFirstResponder(nil)` + `makeKey`, and `NSApp.activate` + `makeKey` all leave the panel non-key.
- Run-loop mode isn't the cause: deferring the key take to the default mode changed nothing.
- With the gate open at mouse-down, the click keys the panel and the app activates. The field keeps focus, typed keys land in the draft, and this holds over two rounds with state and transcript updates every 100 ms.
- So serve's state pushes aren't the cause, and serve needed no change.

**Fix.**
- `OrchestratorClickKey` (`OrchestratorComposerInput.swift`): for a left mouse-down on an editable, visible text field or text view of a non-key panel, `canBecomeKey` is true for the length of that click. SwiftUI hit-tests to its hosting view, so the field is found by frame. The field's owner (composer, notes, card) then opens its session as before.
- `OrchestratorKeyGate.canBecomeKey` and `deliver`: they note the frontmost app before the click keys the panel, so Esc and send still hand focus back.
- The panel class and the harness `KeyablePanel` use the gate in `canBecomeKey` and `sendEvent`.
- A DEBUG-only `os` Logger line (subsystem `boringnotch.orch`, category `key`) marks each such click.

**Checks.**
- Unit harness prints OK. The new `Tests/QuickFocusTests.swift` fails without the fix (`a click into the field keys the panel`).
- `run.sh --hittest`: composer click, draft survives, segment, capsule and notes still pass. Its two FAIL lines (run log open/close, so "a click target did not respond") fail the same way on the base code.
- Debug and Release (`ENABLE_HARDENED_RUNTIME=NO`, ad-hoc) BUILD SUCCEEDED into `./build/dd-Debug` and `./build/dd-Release`.
