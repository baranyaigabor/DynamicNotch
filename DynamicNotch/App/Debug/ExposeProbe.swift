#if DEBUG
import AppKit

/// `-hold expose` opens Mission Control twice and prints when the monitor notices.
@MainActor
enum ExposeProbe {
    /// `-fullscreen <program>`: also goes to a full screen window of that program out of Mission Control and back,
    /// and prints every change of what the notch does. `state` says "shown", "tucked" or "hidden".
    static func run(_ monitor: ExposeMonitor, _ state: @escaping () -> String) async {
        setlinebuf(stdout)
        let start = Date.now
        func log(_ text: String) { print("EXPOSE", String(format: "%6.0f", Date.now.timeIntervalSince(start) * 1000), text) }
        let notify = monitor.onChange
        monitor.onChange = { log($0 ? "OPEN" : "CLOSED"); notify?($0) }
        let space = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { log("space changed") }
        }
        defer { NSWorkspace.shared.notificationCenter.removeObserver(space) }
        /// Control and an arrow, as anybody would do it. Up is Mission Control, left and right change desktops.
        func press(_ key: CGKeyCode) {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down)
                event?.flags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
                event?.post(tap: .cghidEventTap)
            }
        }
        let sampler = Task {
            var last = ""
            while !Task.isCancelled {
                // Seen independently of the monitor.
                let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
                let isThere = windows.contains { $0[kCGWindowOwnerName as String] as? String == "WindowManager" && $0[kCGWindowLayer as String] as? Int == 19 }
                let now = state() + (isThere ? ", REALLY OPEN" : "")
                if now != last { log("notch \(now)"); last = now }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { sampler.cancel() }
        if let program = UserDefaults.standard.string(forKey: "fullscreen") {
            let full = Process()
            full.executableURL = URL(fileURLWithPath: program)
            func step(_ key: CGKeyCode, _ label: String) { log("---- \(label)"); press(key) }
            func missionControl(_ label: String) { step(126, label) }
            func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
            log("---- full screen window opens")
            try? full.run()
            await wait(3)
            step(123, "swipe to the desktop"); await wait(1.6)
            missionControl("Mission Control on the desktop"); await wait(1.2)
            step(124, "choose the full screen window"); await wait(1.2)
            missionControl("close onto it"); await wait(1.8)
            missionControl("Mission Control in full screen"); await wait(2)
            step(123, "choose the desktop"); await wait(1.6)
            missionControl("close onto it"); await wait(2)
            full.terminate()
            try? await Task.sleep(for: .seconds(0.5))
            return print("EXPOSE DONE")
        }
        // What an ordinary new window costs, and that it is not taken for Mission Control.
        let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 300, height: 200), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(0.6))
        window.orderOut(nil)
        try? await Task.sleep(for: .seconds(0.6))
        log("after an ordinary window: \(monitor.isOpen)")
        for name in ["Mission Control", "Mission Control 2"] {
            log("---- open \(name)")
            press(126)
            try? await Task.sleep(for: .seconds(1.6))
            log("---- close \(name)")
            press(126)
            try? await Task.sleep(for: .seconds(1.8))
        }
        print("EXPOSE DONE")
    }
}
#endif
