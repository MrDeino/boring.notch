import AppKit
import SwiftUI

// Quick e6x: a click into the composer of a notch panel that can't become key yet keys the panel by itself
// (the field's owner opens nothing here), and a click outside any field leaves the panel's key rule alone.
// Real AppKit events on an offscreen panel; no cursor movement. Runs after the other AppKit tests.
@MainActor func runQuickFocusTest() {
    final class Panel: NSPanel {
        override var canBecomeKey: Bool { OrchestratorClickKey.window === self }
        override func sendEvent(_ e: NSEvent) { OrchestratorClickKey.deliver(e, to: self) { super.sendEvent($0) } }
    }
    struct Host: View {
        @State var text = "synthetic draft"
        @FocusState var focused: Bool
        var body: some View {
            VStack(spacing: 0) {
                Color.gray.frame(height: 30) // not a field
                OrchestratorComposerField(text: $text, focused: $focused).frame(width: 220, height: 30)
            }
        }
    }
    func run(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func field(_ v: NSView) -> NSTextField? { (v as? NSTextField) ?? v.subviews.lazy.compactMap(field).first }
    NSApplication.shared.setActivationPolicy(.accessory)
    for target in ["outside", "field"] {
        let p = Panel(contentRect: NSRect(x: -6000, y: -6000, width: 240, height: 60), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Host())
        host.frame = p.contentView!.bounds
        p.contentView!.addSubview(host)
        p.orderFrontRegardless()
        run(0.3)
        guard let tf = field(host) else { preconditionFailure("composer field not mounted") }
        let r = tf.convert(tf.bounds, to: nil)
        let pt = target == "field" ? NSPoint(x: r.midX, y: r.midY) : NSPoint(x: r.midX, y: r.maxY + 15)
        precondition(OrchestratorClickKey.editableText(at: pt, in: p.contentView!) == (target == "field"))
        func ev(_ t: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: t, location: pt, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        NSApp.postEvent(ev(.leftMouseUp), atStart: false)
        NSApp.sendEvent(ev(.leftMouseDown))
        run(0.3)
        precondition(OrchestratorClickKey.window == nil, "the click gate closes after the click")
        if target == "field" {
            precondition(p.isKeyWindow, "a click into the field keys the panel")
            precondition(p.firstResponder is NSTextView, "the field keeps focus")
        } else {
            precondition(!p.isKeyWindow, "a click outside a field must not key the panel")
        }
        p.close()
    }
}
