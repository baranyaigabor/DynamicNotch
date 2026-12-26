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
            shot("\(name)-home", geometry, services, folder) { $0.expand(.home) }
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
        machine.expand(.home)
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
        window.orderOut(nil)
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
