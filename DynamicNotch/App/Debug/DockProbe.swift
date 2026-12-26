#if DEBUG
import AppKit

/// Opens Siri, types, closes it and prints every frame its panel takes.
@MainActor
enum DockProbe {
    static func run(_ state: @escaping () -> String) async {
        setlinebuf(stdout)
        let start = Date.now
        func log(_ text: String) { print("DOCK", String(format: "%6.0f", Date.now.timeIntervalSince(start) * 1000), text) }
        guard AXIsProcessTrusted(), let siri = NSRunningApplication.runningApplications(withBundleIdentifier: CampoDockingService.campo).first else { return print("DOCK DONE no access") }
        let app = AXUIElementCreateApplication(siri.processIdentifier)
        func panel() -> AXUIElement? { app.elements(kAXWindowsAttribute).first { $0.string(kAXSubroleAttribute) != kAXStandardWindowSubrole } }
        func visible() -> Bool {
            (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).contains { $0[kCGWindowOwnerPID as String] as? pid_t == siri.processIdentifier && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
        }
        func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
            for down in [true, false] { let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down); event?.flags = flags; event?.post(tap: .cghidEventTap) }
        }
        let sampler = Task {
            var last = ""
            while !Task.isCancelled {
                let window = panel()
                let line = "visible=\(visible()) frame=\(window?.frame.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-") | \(state())"
                if line != last { log(line); last = line }
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
        CampoDockingService.trace = { log($0) }
        let own = Int64(ProcessInfo.processInfo.processIdentifier)
        // Tells the user's own input apart from the probe's, without looking at it.
        let input = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
            if event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != own { log("USER \(event.type == .keyDown ? "key" : "click")") }
        }
        let mouse = CGEvent(source: nil)?.location ?? .zero
        let main = CGDisplayBounds(CGMainDisplayID()), other = NSScreen.screens.dropFirst().compactMap(\.displayID).map { CGDisplayBounds($0) }.first ?? main
        log("mouse \(NSEvent.mouseLocation)")
        // `-hand YES` checks that a position chosen on another display survives.
        let hand = UserDefaults.standard.bool(forKey: "hand")
        var original: CGPoint?
        for (round, display) in (hand ? [other, main, other] : [main, main, other, main]).enumerated() {
            CGWarpMouseCursorPosition(CGPoint(x: display.midX, y: display.maxY - 200))
            CGAssociateMouseAndMouseCursorPosition(1)
            try? await Task.sleep(for: .milliseconds(700))
            log("-- open \(round) on \(display)"); key(49, .maskCommand)
            try? await Task.sleep(for: .milliseconds(1500))
            if hand, display == other, let window = panel(), visible(), let frame = window.frame, frame.width < display.width * 0.8 {
                log("-- opened at \(frame)")
                if let original { log("-- put back"); window.move(to: original) } else {
                    original = frame.origin
                    log("-- moved by hand"); window.move(to: CGPoint(x: frame.minX - 90, y: frame.minY + 200))
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            // Never type into another app.
            if !hand, display == main { for code: CGKeyCode in [1, 0] where visible() { log("-- type"); key(code); try? await Task.sleep(for: .milliseconds(900)) } }
            for _ in 0..<3 where visible() { log("-- escape"); key(53); try? await Task.sleep(for: .milliseconds(600)) }
        }
        CGWarpMouseCursorPosition(mouse)
        input.map(NSEvent.removeMonitor)
        sampler.cancel()
        print("DOCK DONE")
    }
}
#endif
