#if DEBUG
import AppKit

/// `-hold drag` drags the first file out of a folder in the Dock to the notch, lets go there and takes it off the shelf again.
/// `-edge YES` pushes on to the edge of the display, where macOS opens Mission Control. `-mission YES` opens it there for sure.
@MainActor
enum DragProbe {
    /// `-text <program>`: a window right below the notch from which text is dragged to a field close to the notch. It has to arrive there.
    private static func runText(_ program: String, _ state: @escaping () -> String) async {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: program)
        try? helper.run()
        try? await Task.sleep(for: .seconds(1))
        let middle = NSScreen.screens[0].frame.midX
        func mouse(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        let from = CGPoint(x: middle, y: 300), to = CGPoint(x: middle + 60, y: 75)
        mouse(.leftMouseDown, from); try? await Task.sleep(for: .seconds(0.1))
        for step in 1...75 {
            let part = min(1, Double(step) / 30)
            mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part + Double(step % 2), y: from.y + (to.y - from.y) * part))
            try? await Task.sleep(for: .milliseconds(12))
        }
        EventProbe.log("DRAG notch \(state())")
        mouse(.leftMouseUp, to); try? await Task.sleep(for: .seconds(0.6))
        helper.terminate()
    }

    static func run(shelf: ShelfStore, _ state: @escaping () -> String) async {
        setlinebuf(stdout)
        func log(_ text: String) { EventProbe.log("DRAG " + text) }
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        defer { print("EXPOSE DONE") }
        if let program = UserDefaults.standard.string(forKey: "text") { return await runText(program, state) }
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
            var value: CFTypeRef?
            AXUIElementCopyAttributeValue(element, name as CFString, &value)
            return value
        }
        func frame(_ element: AXUIElement) -> CGRect {
            var point = CGPoint.zero, size = CGSize.zero
            if let value = attribute(element, kAXPositionAttribute) { AXValueGetValue(value as! AXValue, .cgPoint, &point) }
            if let value = attribute(element, kAXSizeAttribute) { AXValueGetValue(value as! AXValue, .cgSize, &size) }
            return CGRect(origin: point, size: size)
        }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        let lists = attribute(app, kAXChildrenAttribute) as? [AXUIElement] ?? []
        let items = lists.flatMap { attribute($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        guard let folder = items.last(where: { attribute($0, kAXSubroleAttribute) as? String == "AXFolderDockItem" }) else { return log("no folder in the Dock") }
        let home = NSEvent.mouseLocation, height = NSScreen.screens[0].frame.height, middle = NSScreen.screens[0].frame.midX
        func mouse(_ type: CGEventType, _ point: CGPoint) {
            let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = []
            event?.post(tap: .cghidEventTap)
        }
        func missionControl() {
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: 126, keyDown: down)
                event?.flags = [.maskControl, .maskSecondaryFn, .maskNumericPad]
                event?.post(tap: .cghidEventTap)
            }
        }
        let icon = frame(folder)
        let at = CGPoint(x: icon.midX, y: icon.midY)
        mouse(.leftMouseDown, at); await wait(0.05); mouse(.leftMouseUp, at); await wait(1)
        // The files stand above the icon as a fan or in a grid.
        var file: CGPoint?
        search: for dy in stride(from: 60.0, through: 260, by: 10) {
            for dx in [0.0, 6, 12, 20, 30, -20, -60] {
                let point = CGPoint(x: icon.midX + dx, y: icon.minY - dy)
                var hit: AXUIElement?
                AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
                guard let hit, attribute(hit, kAXURLAttribute) != nil || attribute(hit, kAXTitleAttribute) as? String != nil, !CFEqual(hit, folder) else { continue }
                let box = frame(hit)
                if box.width > 10, box.maxY < icon.minY + 10 { file = CGPoint(x: box.midX, y: box.midY); log("file at \(box)"); break search }
            }
        }
        if file == nil {
            func dump(_ element: AXUIElement, _ depth: Int) {
                guard depth < 6 else { return }
                let kids = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
                for kid in kids.prefix(8) { log("\(depth) \(attribute(kid, kAXRoleAttribute) as? String ?? "") \(attribute(kid, kAXSubroleAttribute) as? String ?? "") \(frame(kid))"); if depth > 0 || kids.count < 8 { dump(kid, depth + 1) } }
            }
            log("icon \(icon)"); dump(folder, 1)
            for window in attribute(app, kAXChildrenAttribute) as? [AXUIElement] ?? [] { log("root \(attribute(window, kAXRoleAttribute) as? String ?? "") \(frame(window))") }
        }
        guard let start = file else { log("no file found"); mouse(.leftMouseDown, at); mouse(.leftMouseUp, at); return }
        var last = ""
        let board = NSPasteboard(name: .drag)
        log("board before \(board.changeCount)")
        let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { _ in
            MainActor.assumeIsolated {
                let now = "event: count \(board.changeCount), types \(board.types?.map { $0.rawValue } ?? [])"
                if now != last { last = now; log(now) }
            }
        }
        defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        let sampler = Task {
            var last = ""
            while !Task.isCancelled {
                let now = state()
                if now != last { last = now; log("notch \(now)") }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        defer { sampler.cancel() }
        func glide(_ from: CGPoint, _ to: CGPoint, _ steps: Int) async {
            for step in 1...steps {
                let part = Double(step) / Double(steps)
                mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)); await wait(0.01)
            }
        }
        mouse(.mouseMoved, start); await wait(0.2)
        mouse(.leftMouseDown, start); await wait(0.15)
        let near = CGPoint(x: middle + 60, y: 66), over = CGPoint(x: middle + 60, y: 20), edge = CGPoint(x: middle + 60, y: 0)
        await glide(start, CGPoint(x: middle + 30, y: 300), 40); log("---- 300 below")
        await glide(CGPoint(x: middle + 30, y: 300), near, 25); log("---- near"); await wait(0.5)
        await glide(near, over, 6); log("---- on the notch"); await wait(0.5)
        if UserDefaults.standard.bool(forKey: "edge") {
            await glide(over, edge, 4); log("---- at the edge")
            if UserDefaults.standard.bool(forKey: "mission") { missionControl() }
            for _ in 0..<60 { mouse(.leftMouseDragged, edge); await wait(0.01) }
            await glide(edge, CGPoint(x: middle + 60, y: 110), 10); log("---- on the shelf"); await wait(0.8)
        }
        // Never Escape: the app in front would get it. Over the notch nothing happens to a file, whoever takes it.
        let before = shelf.items
        var zone = CGPoint(x: middle + 90, y: 110)
        await glide(over, zone, 8); await wait(0.2)
        if !state().contains("over shelf") { log("NOT over the shelf"); await glide(zone, edge, 6); zone = edge }
        mouse(.leftMouseUp, zone); await wait(1)
        let new = shelf.items.filter { item in !before.contains { $0.id == item.id } }
        log("let go at \(zone), new on the shelf: \(new.count)")
        new.forEach(shelf.remove)
        if UserDefaults.standard.bool(forKey: "mission") { missionControl(); await wait(1) }
        mouse(.mouseMoved, CGPoint(x: home.x, y: height - home.y))
        await wait(0.6)
    }
}
#endif
