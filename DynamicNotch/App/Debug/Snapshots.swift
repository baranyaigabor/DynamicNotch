#if DEBUG
import SwiftUI

/// `DynamicNotch -snapshots <folder>` renders every state to PNG files without
/// touching the screen. Used for the README and for checking layouts.
@MainActor
enum Snapshots {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // `-only timer` renders just the shots with that word in their name.
        let only = UserDefaults.standard.string(forKey: "only")
        if only == nil { settings(to: folder); wheel(to: folder) }
        if only == nil || only == "timer" { timerWheels(to: folder) }
        if only == nil || only == "swipe" { scheduleWheel() }
        if only == nil || only == "shelf-pages" { shelfPages(to: folder) }
        if only == nil || only == "clear-motion" { clearMotion(to: folder) }
        if only == nil || only == "mute-motion" { muteMotion(to: folder) }
        if only == nil || only == "lyrics-motion" { lyricsMotion(to: folder) }
        if only == nil || only == "home-motion" { homeMotion(to: folder) }
        if only == nil || only == "tuck-motion" { tuckMotion(to: folder) }
        if UserDefaults.standard.bool(forKey: "quick") { return }
        let services = AppServices.preview()
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let modes: [(String, NotchGeometry)] = [
            ("notch", NotchGeometry(mode: .notch, screenFrame: screen, restingSize: CGSize(width: 190, height: 32))),
            ("island", NotchGeometry(mode: .island, screenFrame: screen, restingSize: CGSize(width: 120, height: 28))),
        ]
        let media = Activity(kind: .media, title: "Midnight City")
        for (name, geometry) in modes {
            shot("\(name)-idle", geometry, services, folder) { _ in }
            shot("\(name)-media", geometry, services, folder) { $0.setActivities([media]) }
            shot("\(name)-split", geometry, services, folder) {
                $0.setActivities([media, Activity(kind: .timer, title: "Timer", startedAt: .now, endsAt: .now + 754)])
            }
            shot("\(name)-meeting", geometry, services, folder) {
                $0.setActivities([Activity(kind: .meeting, title: "Standup", endsAt: .now + 272, url: URL(string: "https://meet.google.com/x"))])
            }
            shot("\(name)-volume", geometry, services, folder) { $0.present(.volume(level: 0.6, muted: false)) }
            shot("\(name)-battery", geometry, services, folder) { $0.present(.battery(percent: 82, charging: true, pluggedIn: true)) }
            shot("\(name)-airpods", geometry, services, folder) { $0.present(.bluetooth(name: "AirPods Pro", symbol: "airpods", battery: 90, connected: true)) }
            homeShots(name, geometry, services, folder)
            shot("\(name)-calendar", geometry, services, folder) { $0.expand(.calendar) }
            for (panel, label) in [(HomePanel.timer, "timer"), (.customTimer, "timer-custom")] {
                shot("\(name)-\(label)", geometry, services, folder) { $0.expand(.home); $0.panel = panel }
            }
            services.timer.start(seconds: 0.01)
            RunLoop.main.run(until: .now + 0.1)
            let ringing = Activity(kind: .timer, isRinging: true)
            shot("\(name)-timer-done", geometry, services, folder) { $0.setActivities([ringing, media]); $0.expand() }
            shot("\(name)-timer-stop", geometry, services, folder) { $0.setActivities([ringing, media]) }
            services.timer.cancel()
            shot("\(name)-shelf", geometry, services, folder) { $0.expand(.shelf) }
            shot("\(name)-agents", geometry, services, folder) { $0.expand(.agents) }
            if name == "notch" {
                scheduleShots(geometry, services, folder)
            }
            shot("\(name)-reminders", geometry, services, folder) { $0.expand(.reminders) }
            services.microphone.loadPreview(inCall: true, muted: false)
            shot("\(name)-mic-call", geometry, services, folder) { $0.expand(.home) }
            services.microphone.loadPreview(inCall: true, muted: true)
            shot("\(name)-mic-muted", geometry, services, folder) { $0.setActivities([Activity(kind: .muted)]) }
            shot("\(name)-mic-muted-open", geometry, services, folder) { $0.expand(.home) }
            services.microphone.loadPreview(inCall: true, muted: true, audibleDevice: "iPhone Microphone")
            shot("\(name)-mic-audible", geometry, services, folder) { $0.setActivities([Activity(kind: .muted)]) }
            shot("\(name)-mic-audible-open", geometry, services, folder) { $0.expand(.home) }
            services.microphone.loadPreview(inCall: false, muted: false)
            shot("\(name)-agent-running", geometry, services, folder) { $0.setActivities([Activity(kind: .agent, startedAt: .now - 42)]) }
            shot("\(name)-agent-done", geometry, services, folder) { $0.present(.agent(name: "Claude Code", failed: false)) }
            let recording = Activity(kind: .recording, startedAt: .now)
            shot("\(name)-screen", geometry, services, folder) { $0.setActivities([recording]) }
            shot("\(name)-screen-media", geometry, services, folder) { $0.setActivities([recording, media]) }
            let microphone = Activity(kind: .microphone), camera = Activity(kind: .camera)
            shot("\(name)-dot-mic", geometry, services, folder) { $0.setActivities([microphone]) }
            shot("\(name)-dot-media", geometry, services, folder) { $0.setActivities([microphone, media]) }
            shot("\(name)-dot-split", geometry, services, folder) { $0.setActivities([camera, recording, media]) }
            shot("\(name)-siri", geometry, services, folder) { $0.dock(aura: true) }
        }
    }

    static func settings(to folder: URL) {
        let window = SettingsWindow(services: .preview()) {}.snapshotWindow
        guard let tabs = window.contentViewController as? NSTabViewController else { return }
        window.setFrameOrigin(CGPoint(x: -5000, y: -5000))
        window.orderFrontRegardless()
        for (index, pane) in SettingsPane.allCases.enumerated() {
            tabs.selectedTabViewItemIndex = index
            RunLoop.main.run(until: .now + 0.7)
            guard let frame = window.contentView?.superview, let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { continue }
            frame.cacheDisplay(in: frame.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "settings-\(pane).png"))
        }
        window.orderOut(nil)
    }

    /// Scrolls the real scroll view behind the day wheel and prints what gets selected.
    static func wheel(to folder: URL) {
        let services = AppServices.preview(), machine = NotchStateMachine(geometry: NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), restingSize: CGSize(width: 185, height: 32)))
        machine.expand(.calendar)
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(.gray))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 760, height: 250), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        func wait(_ seconds: Double) { RunLoop.main.run(until: .now + seconds) }
        func day() -> Int { DayIndex.index(of: services.calendar.selectedDay) - DayIndex.index(of: .now) }
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, (scroll.documentView?.frame.width ?? 0) > 10_000 { return scroll }
            return view.subviews.lazy.compactMap(find).first
        }
        func save(_ name: String) {
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name))
        }
        wait(1.2)
        print("WHEEL start", day(), "untouched", services.calendar.events.count == 3); save("wheel-start.png")
        guard let scroll = find(host) else { return print("WHEEL no scroll view") }
        let cell = (scroll.documentView?.frame.width ?? 0) / 73_001
        print("WHEEL cell", cell, "viewport/7", scroll.contentView.bounds.width / 7, "middle cell", scroll.contentView.bounds.midX / cell - 36_500)
        for step in [3.0, 40, -50, 400] {
            scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX + cell * step, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            wait(0.5)
            print("WHEEL scrolled \(Int(step)) days ->", day(), "loaded matches", services.calendar.loadedDay == services.calendar.selectedDay)
        }
        save("wheel-far.png")
        // Same path as the arrow buttons: one week, animated, directly selected.
        let weekStart = scroll.contentView.bounds.minX, start = day()
        services.calendar.selectedDay = DayIndex.date(at: DayIndex.index(of: services.calendar.selectedDay) + 7)
        wait(0.12); let half = scroll.contentView.bounds.minX
        wait(0.7); print("WHEEL week ->", day() - start, "moved cells", ((scroll.contentView.bounds.minX - weekStart) / cell).rounded(), "animated", half > weekStart && half < scroll.contentView.bounds.minX)
        let before = scroll.contentView.bounds.minX
        services.calendar.returnToToday()
        wait(0.1); let middle = scroll.contentView.bounds.minX
        wait(0.8); print("WHEEL returned ->", day(), "animated", middle != before && middle != scroll.contentView.bounds.minX)
        save("wheel-end.png")
        window.orderOut(nil)
    }

    /// Films what happens on Home when the timer opens and closes and when the lyrics are switched off and on.
    static func homeMotion(to folder: URL) {
        let services = AppServices.preview()
        guard let item = services.media.nowPlaying else { return }
        services.settings.onlineLyrics = true
        services.lyrics.loadPreview(.synced((0..<12).map { .init(time: 70 + Double($0) * 6, text: "Invented line number \($0 + 1)") }), for: item)
        let machine = NotchStateMachine(geometry: NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), restingSize: CGSize(width: 185, height: 32)))
        machine.expand(.home)
        let size = CGSize(width: 700, height: 210)
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: .now + 1)
        let timer = Activity(kind: .timer, title: "Timer", startedAt: .now, endsAt: .now + 300)
        let steps: [() -> Void] = [{ machine.panel = .timer }, { machine.panel = .main }, { services.settings.showsLyrics = false }, { services.settings.showsLyrics = true },
                                   { services.loadPreview(ongoing: [timer]) }, { services.loadPreview(ongoing: []) }]
        let strip = NSImage(size: CGSize(width: size.width * 5, height: size.height * Double(steps.count)))
        for (row, step) in steps.enumerated() {
            let start = Date.now
            step()
            for (column, delay) in [0.04, 0.1, 0.18, 0.28, 0.8].enumerated() {
                RunLoop.main.run(until: start + delay)
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                strip.lockFocus()
                bitmap.draw(in: CGRect(x: size.width * Double(column), y: size.height * Double(steps.count - 1 - row), width: size.width - 6, height: size.height - 6))
                strip.unlockFocus()
            }
        }
        if let data = strip.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "home-motion.png"))
        }
        window.orderOut(nil)
    }

    /// Films the notch leaving for Mission Control and coming back, attached to the edge and as an island.
    static func tuckMotion(to folder: URL) {
        let services = AppServices.preview(), screen = CGRect(x: 0, y: 0, width: 1512, height: 982), size = CGSize(width: 460, height: 70)
        let modes = [NotchGeometry(mode: .notch, screenFrame: screen, restingSize: CGSize(width: 190, height: 32)), NotchGeometry(mode: .island, screenFrame: screen, restingSize: CGSize(width: 120, height: 28))]
        let delays = [0, 0.06, 0.12, 0.2, 0.28, 0.36, 0.6]
        let strip = NSImage(size: CGSize(width: size.width * Double(delays.count), height: size.height * 4))
        for (index, geometry) in modes.enumerated() {
            let machine = NotchStateMachine(geometry: geometry)
            machine.setActivities([Activity(kind: .media, title: "Song"), Activity(kind: .timer, title: "Timer", startedAt: .now, endsAt: .now + 300)])
            let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(.teal))
            let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFrontRegardless()
            RunLoop.main.run(until: .now + 0.8)
            for (row, tucks) in [true, false].enumerated() {
                let start = Date.now
                machine.tuck(tucks)
                for (column, delay) in delays.enumerated() {
                    RunLoop.main.run(until: start + delay + 0.01)
                    guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    strip.lockFocus()
                    bitmap.draw(in: CGRect(x: size.width * Double(column), y: size.height * Double(3 - index * 2 - row), width: size.width - 6, height: size.height - 6))
                    strip.unlockFocus()
                }
            }
            window.orderOut(nil)
        }
        if let data = strip.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "tuck-motion.png"))
        }
    }

    /// Plays an invented song whose lines last 0.8 s and takes a picture in the middle of each.
    static func lyricsMotion(to folder: URL) {
        let services = AppServices.preview()
        services.settings.onlineLyrics = true
        let lines = ["First line of the song", "A second one that is long enough to need two rows", "Third", "", "Fifth, after a pause", "Sixth", "Seventh and last"]
        let item = NowPlaying(title: "Test", artist: "Nobody", album: "", bundleID: "com.apple.Music", isPlaying: true, duration: 60, elapsed: 0, timestamp: .now + 1)
        services.media.loadPreview(item, artwork: nil)
        services.lyrics.loadPreview(.synced(lines.enumerated().map { .init(time: Double($0.offset) * 0.8, text: $0.element) }), for: item)
        let host = NSHostingView(rootView: LyricsView(item: item).frame(width: 306, height: 158).background(.black).environment(services).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 306, height: 158), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        let strip = NSImage(size: CGSize(width: 310 * 4, height: 162 * 2))
        for index in 0..<8 {
            RunLoop.main.run(until: item.timestamp + Double(index) * 0.8 + 0.6)
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            strip.lockFocus()
            bitmap.draw(in: CGRect(x: 310 * (index % 4), y: 162 * (1 - index / 4), width: 306, height: 158))
            strip.unlockFocus()
        }
        if let data = strip.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "lyrics-motion.png"))
        }
        window.orderOut(nil)
    }

    /// One strip of frames for muting and one for unmuting, to see the line being drawn.
    static func muteMotion(to folder: URL) {
        let services = AppServices.preview()
        services.microphone.loadPreview(inCall: true, muted: false)
        let host = NSHostingView(rootView: MicMuteButton().scaleEffect(3).frame(width: 120, height: 84).background(.black).environment(services).environment(\.colorScheme, .dark))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 120, height: 84), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: .now + 0.6)
        let strip = NSImage(size: CGSize(width: 120 * 9, height: 84 * 2))
        for (row, muted) in [true, false].enumerated() {
            let start = Date.now
            services.microphone.loadPreview(inCall: true, muted: muted)
            for frame in 0..<9 {
                RunLoop.main.run(until: start + Double(frame) * 0.05)
                guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: bitmap)
                strip.lockFocus()
                bitmap.draw(in: CGRect(x: 120 * frame, y: 84 * (1 - row), width: 120, height: 84))
                strip.unlockFocus()
            }
            RunLoop.main.run(until: .now + 0.6)
        }
        if let data = strip.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "mute-motion.png"))
        }
        // The compact notch draws the line as it appears.
        services.microphone.loadPreview(inCall: true, muted: true)
        let compact = NSHostingView(rootView: MicMuteLeading().scaleEffect(3).frame(width: 120, height: 84).background(.black).environment(services).environment(\.colorScheme, .dark))
        window.contentView = compact
        let frames = NSImage(size: CGSize(width: 120 * 9, height: 84))
        let start = Date.now
        for frame in 0..<9 {
            RunLoop.main.run(until: start + Double(frame) * 0.06)
            guard let bitmap = compact.bitmapImageRepForCachingDisplay(in: compact.bounds) else { continue }
            compact.cacheDisplay(in: compact.bounds, to: bitmap)
            frames.lockFocus()
            bitmap.draw(in: CGRect(x: 120 * frame, y: 0, width: 120, height: 84))
            frames.unlockFocus()
        }
        if let data = frames.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "mute-motion-compact.png"))
        }
        window.orderOut(nil)
    }

    /// Turns the wheel of the schedule panel forward and then back past today, where it has to stop.
    static func scheduleWheel() {
        final class Model { var day = Calendar.current.startOfDay(for: .now) }
        let model = Model(), today = model.day
        let wheel = DayWheel(day: Binding(get: { model.day }, set: { model.day = $0 }), today: today, startsToday: true).environment(AppServices.preview())
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 290, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: wheel)
        window.orderFrontRegardless()
        func wait(_ seconds: Double) { RunLoop.main.run(until: .now + seconds) }
        func find(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first }
        wait(1)
        guard let scroll = window.contentView.flatMap(find) else { return print("SCHEDULE no scroll view") }
        let cell = (scroll.documentView?.frame.width ?? 0) / 73_001
        func state() -> String {
            "day \(DayIndex.index(of: model.day) - DayIndex.index(of: today)) middle \(Int((scroll.contentView.bounds.midX / cell).rounded(.down)) - 36_500)"
        }
        func jump(_ cells: Double) {
            scroll.contentView.scroll(to: CGPoint(x: scroll.contentView.bounds.minX + cells * cell, y: 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            wait(0.2)
        }
        jump(3); print("SCHEDULE 3 days on:", state())
        jump(-7); print("SCHEDULE 7 days back:", state())
        wait(1); print("SCHEDULE at rest:", state())
        jump(2); print("SCHEDULE 2 days on again:", state())
        jump(1); print("SCHEDULE 1 more:", state())
        jump(12); print("SCHEDULE 12 more:", state())
        window.orderOut(nil)
    }

    /// Goes through nine files by scrolling and by the arrows, adds one and changes the order.
    static func shelfPages(to folder: URL) {
        let services = AppServices.preview(), machine = NotchStateMachine(geometry: NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), restingSize: CGSize(width: 185, height: 32)))
        let files = FileManager.default.temporaryDirectory.appending(path: "shelf-pages-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: files) }
        func file(_ index: Int) -> URL {
            let url = files.appending(path: "File \(index).txt")
            try? Data("File \(index)".utf8).write(to: url)
            return url
        }
        services.shelf.add((1...4).map(file))
        machine.expand(.shelf)
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(.gray))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 760, height: 250), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        func find(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first }
        func report(_ name: String) {
            RunLoop.main.run(until: .now + 0.8)
            let scroll = find(host), clip = scroll?.contentView.bounds ?? .zero
            print("SHELF \(name): files \(services.shelf.items.count), turns \(machine.turnsFiles), taps \(Haptics.detents), first \(((clip.minX / ((clip.width + 6) / 4)) * 100).rounded() / 100)")
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "shelf-pages-\(name).png"))
        }
        func click(_ side: CGFloat) {
            guard let scroll = find(host) else { return }
            let frame = scroll.convert(scroll.bounds, to: nil)
            let point = CGPoint(x: side < 0 ? frame.minX - 19 : frame.maxX + 19, y: frame.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
            }
        }
        report("1-four")
        services.shelf.add([file(5)]); report("2-fifth-added")
        services.shelf.add((6...9).map(file)); report("3-nine")
        click(-1); report("4-page-back")
        click(-1); report("5-start")
        click(-1); report("6-start-again")
        click(1); report("7-page-on")
        services.settings.shelfOrder = .newestFirst; report("8-newest-first")
        click(1); report("9-page-on")
        services.shelf.add([file(10)]); report("10-tenth-added")
        window.orderOut(nil)
        shelfSwipes(services)
        services.shelf.items.dropFirst(3).forEach(services.shelf.remove); report("11-three-left")
    }

    /// Clicks Clear with six files on the shelf and drops one more while they leave: that one has to stay.
    static func clearMotion(to folder: URL) {
        let services = AppServices.preview(), machine = NotchStateMachine(geometry: NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), restingSize: CGSize(width: 185, height: 32)))
        let files = FileManager.default.temporaryDirectory.appending(path: "clear-motion-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: files) }
        func file(_ index: Int) -> URL {
            let url = files.appending(path: "File \(index).txt")
            try? Data("File \(index)".utf8).write(to: url)
            return url
        }
        let size = CGSize(width: 760, height: 250), delays = [0, 0.1, 0.18, 0.26, 0.34, 0.45, 0.8]
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(.gray))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -5000, y: -5000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        let surface = machine.geometry.size(for: .expanded(tab: .shelf))
        let button = CGPoint(x: (size.width + surface.width) / 2 - 48, y: size.height - surface.height + 32)
        let strip = NSImage(size: CGSize(width: size.width * 2, height: size.height * Double(delays.count)))
        for (column, adds) in [false, true].enumerated() {
            services.shelf.add((1...6).map(file))
            machine.expand(.shelf)
            RunLoop.main.run(until: .now + 1)
            let start = Date.now
            for (row, delay) in delays.enumerated() {
                RunLoop.main.run(until: start + delay + 0.01)
                if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    strip.lockFocus()
                    bitmap.draw(in: CGRect(x: size.width * Double(column), y: size.height * Double(delays.count - 1 - row), width: size.width - 6, height: size.height - 6))
                    strip.unlockFocus()
                }
                if row == 0 {
                    for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        if let event = NSEvent.mouseEvent(with: type, location: button, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
                    }
                }
                if row == 1, adds { services.shelf.add([file(7)]) }
            }
            print("CLEAR \(adds ? "with a new file" : "all"): left", services.shelf.items.map(\.name))
        }
        window.orderOut(nil)
        if let data = strip.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data) {
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: "clear-motion.png"))
        }
    }

    /// Trackpad swipes as the window gets them, sent only to a notch that cannot be seen. Off the displays nothing scrolls.
    private static func shelfSwipes(_ services: AppServices) {
        let geometry = NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: -400, width: 1512, height: 982), restingSize: CGSize(width: 185, height: 32))
        let known = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = NotchWindowController(displayID: 0, geometry: geometry, services: services), machine = controller.machine
        guard let window = NSApp.windows.first(where: { !known.contains(ObjectIdentifier($0)) && $0 is NotchPanel }) else { return print("SWIPE no window") }
        window.alphaValue = 0.01
        func find(_ view: NSView) -> NSScrollView? { (view as? NSScrollView) ?? view.subviews.lazy.compactMap(find).first }
        func send(_ point: CGPoint, _ dx: Int32, _ dy: Int32, _ phase: Int64) {
            guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0) else { return }
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            // Without a window the location counts from the bottom of the main display.
            event.location = CGPoint(x: point.x, y: CGDisplayBounds(CGMainDisplayID()).height - point.y)
            if let event = NSEvent(cgEvent: event) { phase == 0 ? window.sendEvent(event) : NSApp.postEvent(event, atStart: false) }
            RunLoop.main.run(until: .now + (phase == 0 ? 0.04 : 0.012))
        }
        func swipe(_ name: String, from place: CGPoint, _ dx: Int32, _ dy: Int32, isWheel: Bool = false) {
            let surface = geometry.surfaceFrame(for: .expanded(tab: .shelf))
            let point = window.convertPoint(fromScreen: CGPoint(x: surface.minX + place.x, y: surface.minY + place.y)), felt = Haptics.detents
            // macOS ignores made-up swipes in scroll views, so the files are turned by events without phases.
            send(point, dx, dy, isWheel ? 0 : 1)
            for _ in 0..<14 { send(point, dx, dy, isWheel ? 0 : 2) }
            if !isWheel { send(point, 0, 0, 4) }
            // The scroll view fetches the rest of a swipe from the queue by itself.
            while let event = NSApp.nextEvent(matching: .scrollWheel, until: .now + 0.05, inMode: .default, dequeue: true) { window.sendEvent(event) }
            RunLoop.main.run(until: .now + 0.8)
            let clip = window.contentView.flatMap(find)?.contentView.bounds ?? .zero
            print("SWIPE \(name): \(machine.state), first \(((clip.minX / ((clip.width + 6) / 4)) * 100).rounded() / 100), taps \(Haptics.detents - felt)")
        }
        let files = CGPoint(x: 450, y: 110), airDrop = CGPoint(x: 90, y: 80), buttons = CGPoint(x: 400, y: 30)
        func open() { machine.expand(.shelf); window.ignoresMouseEvents = true; RunLoop.main.run(until: .now + 0.8) }
        machine.expand(.shelf); window.ignoresMouseEvents = true
        for _ in 0..<14 { RunLoop.main.run(until: .now + 0.15); print("DBG x", window.contentView.flatMap(find)?.contentView.bounds ?? .zero) }
        swipe("files left", from: files, -20, 0, isWheel: true)
        swipe("files right", from: files, 14, 0, isWheel: true)
        swipe("files far left", from: files, -60, 0, isWheel: true)
        swipe("files past the end", from: files, -20, 0, isWheel: true)
        swipe("AirDrop right", from: airDrop, -12, 0); open()
        swipe("buttons right", from: buttons, -12, 0); open()
        swipe("files up", from: files, 0, 12); open()
        services.shelf.items.dropFirst(4).forEach(services.shelf.remove)
        RunLoop.main.run(until: .now + 0.5)
        swipe("four files right", from: files, -12, 0)
        controller.close()
    }

    /// Turns the real scroll views of the timer picker, then starts what they show.
    static func timerWheels(to folder: URL) {
        let services = AppServices.preview(), machine = NotchStateMachine(geometry: NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), restingSize: CGSize(width: 185, height: 32)))
        machine.expand(.home)
        machine.panel = .customTimer
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(.gray))
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: 760, height: 250), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        func find(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView, (scroll.documentView?.frame.height ?? 0) > 10_000 { return [scroll] }
            return view.subviews.flatMap(find)
        }
        func save(_ name: String) {
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name))
        }
        RunLoop.main.run(until: .now + 1)
        save("timer-wheels-start.png")
        let wheels = find(host).sorted { $0.convert(CGPoint.zero, to: nil).x < $1.convert(CGPoint.zero, to: nil).x }
        print("TIMER wheels", wheels.count, "rows", wheels.map { ($0.documentView?.frame.height ?? 0) / NumberWheel.rowHeight },
              "middle", wheels.map { NumberWheel.row(atMiddle: $0.contentView.bounds.midY) })
        for (wheel, rows) in zip(wheels, [1.0, -5, 47]) {
            wheel.contentView.scroll(to: CGPoint(x: 0, y: wheel.contentView.bounds.minY + rows * NumberWheel.rowHeight))
            wheel.reflectScrolledClipView(wheel.contentView)
        }
        RunLoop.main.run(until: .now + 0.6)
        // 0:02:00 turned by +1 h, -5 min and +47 s.
        print("TIMER middle", wheels.map { NumberWheel.row(atMiddle: $0.contentView.bounds.midY) }, "expected", [2401, 5997, 6047])
        save("timer-wheels-turned.png")
        let before = Haptics.detents
        for _ in 0..<10 {
            wheels[1].contentView.scroll(to: CGPoint(x: 0, y: wheels[1].contentView.bounds.minY + NumberWheel.rowHeight))
            wheels[1].reflectScrolledClipView(wheels[1].contentView)
            RunLoop.main.run(until: .now + 0.08)
        }
        print("TIMER detents felt for 10 minutes turned:", Haptics.detents - before)
        window.orderOut(nil)
    }

    private static func shot(_ name: String, _ geometry: NotchGeometry, _ services: AppServices, _ folder: URL,
                             _ configure: (NotchStateMachine) -> Void) {
        if let only = UserDefaults.standard.string(forKey: "only"), !name.contains(only) { return }
        let machine = NotchStateMachine(geometry: geometry)
        configure(machine)
        let size = CGSize(width: 760, height: 250)
        let backdrop = LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.36), Color(red: 0.02, green: 0.30, blue: 0.42)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(backdrop))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: .now + 1)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
        window.orderOut(nil)
    }

    private static func homeShots(_ name: String, _ geometry: NotchGeometry, _ services: AppServices, _ folder: URL) {
        guard let item = services.media.nowPlaying else { return }
        services.settings.onlineLyrics = true
        defer {
            services.loadPreview(ongoing: [])
            services.lyrics.loadPreview(.unavailable, for: item)
        }
        // Invented lines. The sample song is at 1:37.
        let text = ["Streetlights hum a quiet tune", "Paper moons above the bay", "We were running out of June", "Now the night is here to stay", "",
                    "Hold the skyline in your hands, let the colors carry on", "Every window is a star", "Tell me when the dark is gone", "I will find you where you are"]
        let lyrics = LyricsService.State.synced(text.enumerated().map { .init(time: 68 + Double($0.offset) * 5.5, text: $0.element) })
        let duet = LyricsService.State.synced(text.enumerated().map { .init(time: 68 + Double($0.offset) * 5.5, text: $0.element, isSecond: [3, 5, 8].contains($0.offset)) })
        let timer = Activity(kind: .timer, title: "Timer", startedAt: .now - 46, endsAt: .now + 754)
        let many = [Activity(kind: .meeting, title: "Design review", endsAt: .now + 272, url: URL(string: "https://meet.google.com/x")), timer,
                    Activity(kind: .agent, title: "Compare the three cheapest flights to Lisbon", startedAt: .now - 42),
                    Activity(kind: .download, title: "Xcode_27.4_beta.xip", progress: 0.62)]
        for (label, state, ongoing) in [("home", LyricsService.State.unavailable, [Activity]()), ("home-lyrics", lyrics, []), ("home-duet", duet, []), ("home-lyrics-timer", lyrics, [timer]),
                                        ("home-lyrics-many", lyrics, many), ("home-plain", .plain(text.joined(separator: "\n")), []),
                                        ("home-activity", .unavailable, [timer]), ("home-activities", .unavailable, many)] {
            services.lyrics.loadPreview(state, for: item)
            services.loadPreview(ongoing: ongoing)
            shot("\(name)-\(label)", geometry, services, folder) { $0.expand(.home) }
        }
        let artwork = services.media.artwork
        services.lyrics.loadPreview(.off, for: item)
        services.media.loadPreview(nil, artwork: nil)
        for (label, ongoing) in [("home-silent", [Activity]()), ("home-silent-activities", many)] {
            services.loadPreview(ongoing: ongoing)
            shot("\(name)-\(label)", geometry, services, folder) { $0.expand(.home) }
        }
        services.media.loadPreview(item, artwork: artwork)
    }

    private static func scheduleShots(_ geometry: NotchGeometry, _ services: AppServices, _ folder: URL) {
        let calendar = Calendar.current, draft = AgentComposerDraft.shared
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now
        AgentsView.showsSchedule = true
        defer { AgentsView.showsSchedule = false; draft.schedule = .now }
        for (name, schedule) in [("now", AgentTask.Schedule.now), ("once", .once(tomorrow.addingTimeInterval(9 * 3600))), ("daily", .daily(hour: 9, minute: 0)),
                                 ("weekly", .days([3, 4, 1], hour: 20, minute: 0)), ("noday", .days([], hour: 20, minute: 0)), ("past", .once(.now - 3600))] {
            draft.schedule = schedule
            shot("notch-schedule-\(name)", geometry, services, folder) { $0.expand(.agents) }
        }
    }
}

extension AppServices {
    /// Invented sample data in a throwaway defaults suite.
    static func preview() -> AppServices {
        let defaults = UserDefaults(suiteName: "com.dynamicnotch.preview") ?? .standard
        defaults.removePersistentDomain(forName: "com.dynamicnotch.preview")
        let services = AppServices(settings: AppSettings(defaults: defaults), shelf: ShelfStore(defaults: defaults))
        services.media.loadPreview(NowPlaying(title: "Neon Skyline", artist: "The Sample Band", album: "Demo", bundleID: "com.apple.Music", isPlaying: false,
                                              duration: 243, elapsed: 97, isLiked: true), artwork: artwork())
        let day = Calendar.current.startOfDay(for: .now)
        func event(_ title: String, _ hour: Double, _ length: Double, _ color: NSColor, link: String? = nil, allDay: Bool = false) -> CalendarEvent {
            let start = day.addingTimeInterval(hour * 3600)
            return CalendarEvent(id: title, title: title, start: start, end: start.addingTimeInterval(length * 3600), isAllDay: allDay,
                                 color: color.cgColor, meetingURL: link.flatMap(URL.init))
        }
        services.calendar.loadPreview([
            event("Release day", 0, 24, .systemPurple, allDay: true),
            event("Design review", 23.5, 0.49, .systemBlue, link: "https://meet.google.com/abc"),
            event("Dinner", 19, 2, .systemOrange),
        ])
        services.reminders.loadPreview([
            ReminderItem(id: "1", title: "Send the invoice", due: day.addingTimeInterval(-15 * 3600), hasTime: true, list: "Work", color: NSColor.systemBlue.cgColor),
            ReminderItem(id: "2", title: "Dentist", due: day.addingTimeInterval(9 * 3600), hasTime: true, list: "Personal", color: NSColor.systemOrange.cgColor),
            ReminderItem(id: "3", title: "Water the plants", due: day, hasTime: false, list: "Home", color: NSColor.systemGreen.cgColor, isCompleted: true),
            ReminderItem(id: "4", title: "Buy a birthday present and wrap it before the weekend", due: day, hasTime: false, list: "Home", color: NSColor.systemGreen.cgColor),
        ])
        services.agents.loadPreview([
            AgentTask(prompt: "Compare the three cheapest flights to Lisbon", provider: .codex, status: .running, startedAt: .now - 42),
            AgentTask(prompt: "Summarize today's Swift news", provider: .claude, schedule: .days(AgentTask.Schedule.workweek, hour: 8, minute: 30), nextRun: day.addingTimeInterval(32.5 * 3600)),
            AgentTask(prompt: "Check my site for broken links", provider: .claude, status: .done, finishedAt: .now - 900,
                      result: "All 48 links work. Two of them redirect: /docs and /blog. Update them to save visitors a round trip.", isUnread: true),
            AgentTask(prompt: "Update the changelog", provider: .codex, status: .failed, finishedAt: .now - 7200, result: "Codex is signed out."),
        ], availability: [.claude: .ready, .codex: .ready, .antigravity: .ready, .t3code: .ready])
        return services
    }

    private static func artwork() -> CGImage? {
        let renderer = ImageRenderer(content: LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { Image(systemName: "waveform").font(.system(size: 54, weight: .bold)).foregroundStyle(.white) }
            .frame(width: 120, height: 120))
        renderer.scale = 2
        return renderer.cgImage
    }
}
#endif
