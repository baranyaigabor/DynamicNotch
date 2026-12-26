#if DEBUG
import AppKit

/// `-hold keys` presses the volume and brightness keys with and without the key tap and prints
/// which windows of other processes appear. The levels end where they started.
@MainActor
enum KeyProbe {
    static func run(_ tapped: (Bool) -> Void, level: () -> String) async {
        setlinebuf(stdout)
        guard AXIsProcessTrusted() else { return print("KEYS DONE no accessibility access") }
        func post(_ code: Int) {
            for down in [true, false] {
                let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
                NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                   subtype: 8, data1: code << 16 | (down ? 0xA : 0xB) << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
            }
        }
        func windows() -> [Int: String] {
            let own = ProcessInfo.processInfo.processIdentifier
            var found: [Int: String] = [:]
            for window in CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [] {
                guard window[kCGWindowOwnerPID as String] as? pid_t != own, let id = window[kCGWindowNumber as String] as? Int,
                      (window[kCGWindowLayer as String] as? Int ?? 0) > 0, let size = window[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
                found[id] = "\(window[kCGWindowOwnerName as String] ?? "?") \(Int(size["Width"] ?? 0))x\(Int(size["Height"] ?? 0))"
            }
            return found
        }
        // Tells the user's own presses apart from the probe's.
        let own = Int64(ProcessInfo.processInfo.processIdentifier)
        var foreign = 0
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { event in
            if event.subtype.rawValue == 8, event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) != own { foreign += 1 }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        for isOn in [false, true] {
            tapped(isOn)
            for (name, up, down) in [("volume", 0, 1), ("brightness", 2, 3)] {
                try? await Task.sleep(for: .seconds(2.8))
                let before = windows(), start = level()
                var seen: Set<String> = [], middle = ""
                post(up)
                for step in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(20))
                    if step == 15 { middle = level(); post(down) }
                    for (id, text) in windows() where before[id] != text { seen.insert(text) }
                }
                print("KEYS tap \(isOn ? "on " : "off") \(name): levels \(start) -> \(middle) -> \(level()), user presses: \(foreign), new windows: \(seen.isEmpty ? "none" : seen.sorted().joined(separator: ", "))")
            }
        }
        print("KEYS DONE")
    }
}
#endif
