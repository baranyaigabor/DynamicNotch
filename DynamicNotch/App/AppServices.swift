import AppKit
import SwiftUI

/// Creates the modules, connects their callbacks and starts only what is enabled.
@MainActor @Observable
final class AppServices {
    let settings: AppSettings
    let power = PowerStateMonitor()
    let media = MediaRemoteService()
    let calendar = CalendarService()
    let shelf: ShelfStore
    let timer = TimerService()
    let lyrics = LyricsService(sides: LyricSides())
    let agents = AgentTaskService()
    let reminders = ReminderService()
    let microphone = MicMuteService()
    /// Everything that is going on right now, most important first. For Home.
    private(set) var ongoing: [Activity] = []
    /// The half of the shelf files are held over.
    private(set) var dropZone: ShelfZone?
    /// Lyrics to show beside the player, if there are any and the user wants to see them.
    var showsLyrics: Bool { settings.showsLyrics && media.nowPlaying != nil && lyrics.hasText }
    @ObservationIgnored let bridge = MenuBarAXBridge()
    @ObservationIgnored private let alarm: TimerAlarm
    @ObservationIgnored private let activities = LiveActivityManager()
    @ObservationIgnored private let hud = SystemHUDMonitor()
    @ObservationIgnored private let privacy = PrivacyMonitor()
    @ObservationIgnored private let downloads = DownloadMonitor()
    @ObservationIgnored private let docking = CampoDockingService()
    @ObservationIgnored private let drag = DragMonitor()
    @ObservationIgnored private let fullscreen = FullscreenMonitor()
    @ObservationIgnored private let expose = ExposeMonitor()
    @ObservationIgnored private var windows: [CGDirectDisplayID: NotchWindowController] = [:]
    @ObservationIgnored private var uncovering: Task<Void, Never>?
    @ObservationIgnored private var unreadTasks: Set<AgentTask.ID> = []
    @ObservationIgnored private var pausedMedia: Task<Void, Never>?
    @ObservationIgnored private var settingsWindow: SettingsWindow?

    init(settings: AppSettings = AppSettings(), shelf: ShelfStore = ShelfStore()) {
        self.settings = settings
        self.shelf = shelf
        alarm = TimerAlarm(settings: settings)
    }

    func start() {
        connect()
        power.start()
        apply()
        let center = NotificationCenter.default
        _ = center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateWindows() }
        }
        // Posted when any app's Accessibility grant changes. The new value is readable a moment later.
        _ = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                self?.apply()
            }
        }
    }

    /// The microphone first: whatever happens while quitting, it must not stay muted.
    func stop() { microphone.stop(); reminders.stop(); agents.stop(); media.stop() }

    private func connect() {
        settings.onChange = { [weak self] in self?.apply() }
        power.onChange = { [weak self] in self?.apply() }
        activities.onChange = { [weak self] list in
            self?.windows.values.forEach { $0.machine.setActivities(list) }
            self?.ongoing = list.filter { $0.kind != .media && !$0.kind.isPrivacyDot }.sorted { $0.priority > $1.priority }
        }
        media.onChange = { [weak self] in self?.mediaChanged() }
        timer.onChange = { [weak self] in self?.activities.set($0, for: .timer) }
        timer.onRing = { [weak self] rings in
            guard let self else { return }
            rings ? self.alarm.start() : self.alarm.stop()
            self.updateVisibility()
        }
        privacy.onChange = { [weak self] kind, activity in self?.activities.set(activity, for: kind) }
        microphone.onChange = { [weak self] in
            guard let self else { return }
            self.activities.set(self.microphone.isMuted ? Activity(kind: .muted) : nil, for: .muted)
            // Also brings a window where none is wanted otherwise.
            self.updateWindows()
        }
        agents.onChange = { [weak self] in
            guard let self else { return }
            let unread = self.agents.tasks.filter(\.isUnread)
            if let new = unread.first(where: { !self.unreadTasks.contains($0.id) }) {
                self.windows.values.forEach { $0.machine.present(.agent(name: new.provider.title, failed: new.lastRunFailed == true)) }
            }
            self.unreadTasks = Set(unread.map(\.id))
            let running = self.agents.tasks.filter { $0.status == .running }
            self.activities.set(running.isEmpty ? nil : Activity(kind: .agent, title: running[0].prompt, startedAt: running.compactMap(\.startedAt).min()), for: .agent)
        }
        downloads.onChange = { [weak self] in self?.activities.set($0, for: .download) }
        bridge.onChange = { [weak self] in self?.activities.set($0, for: .bridged) }
        calendar.onMeeting = { [weak self] event in
            self?.activities.set(event.map { Activity(kind: .meeting, title: $0.title, endsAt: $0.start, url: $0.meetingURL) }, for: .meeting)
        }
        hud.onEvent = { [weak self] type in self?.windows.values.forEach { $0.machine.present(type) } }
        hud.canShow = { [weak self] in
            guard let self else { return false }
            let id = NSScreen.containing(NSEvent.mouseLocation)?.displayID
            guard let window = id.flatMap({ self.windows[$0] }) ?? self.windows.values.first else { return false }
            return !window.isHidden && window.machine.canPresent
        }
        drag.area = { [weak self] in
            NSScreen.containing(NSEvent.mouseLocation)?.displayID.flatMap { self?.windows[$0] }?.dropArea(near: NSEvent.mouseLocation)
        }
        drag.onHover = { [weak self] zone in
            guard let self, zone != self.dropZone else { return }
            self.dropZone = zone
            if zone != nil { Haptics.tap(self.settings) }
        }
        drag.onFiles = { [weak self] urls, zone in
            if zone == .airDrop { AirDropService.send(urls) } else { self?.shelf.add(urls) }
        }
        drag.onBegan = { [weak self] in
            guard let self, let window = NSScreen.containing(NSEvent.mouseLocation)?.displayID.flatMap({ self.windows[$0] }) else { return nil }
            window.dragBegan(opensShelf: true)
            return window.machine.geometry.surfaceFrame(for: .expanded(tab: .shelf))
        }
        drag.onEnded = { [weak self] in self?.windows.values.forEach { $0.dragEnded() } }
        fullscreen.onChange = { [weak self] covered in
            guard let self else { return }
            self.uncovering?.cancel()
            guard self.windows.contains(where: { $0.value.isHidden && !covered.contains($0.key) }) else { return self.updateVisibility() }
            // Opening Mission Control leaves the full screen a moment before it is noticed. Without the wait the notch would dart out.
            self.uncovering = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                if !Task.isCancelled { self?.updateVisibility() }
            }
        }
        expose.onChange = { [weak self] _ in
            guard let self else { return }
            // It may close on another desktop than it opened on. Where the notch is to stay away, it must not show up first.
            if !self.expose.isOpen { self.fullscreen.refresh() }
            self.updateVisibility()
        }
        docking.surfaceBottom = { [weak self] id in
            self?.windows[id].flatMap { $0.isHidden ? nil : $0.machine.geometry.topGap + $0.machine.geometry.size(for: .siriAura).height }
        }
        docking.onChange = { [weak self] dock in
            guard let self else { return }
            for (id, window) in self.windows {
                if let dock, dock.displayID == id { window.machine.dock(aura: dock.showsAura && self.settings.siriAura) } else { window.machine.undock() }
            }
        }
    }

    /// Idempotent: called for every settings, lock and permission change.
    private func apply() {
        updateWindows()
        for window in windows.values where window.machine.tabs != settings.tabs { window.machine.tabs = settings.tabs }
        let awake = !power.isSuspended
        settings.media && awake ? media.start() : media.stop()
        calendar.announcesMeetings = settings.meetingCountdown
        settings.calendar ? calendar.start() : calendar.stop()
        if awake { calendar.refresh() }
        settings.privacyIndicators && awake ? privacy.start() : privacy.stop()
        privacy.watchesScreen = settings.screenIndicator && awake
        // Tasks and a muted call go on behind a locked screen.
        settings.agents ? agents.start() : agents.stop()
        settings.reminders ? reminders.start() : reminders.stop()
        settings.microphoneMute ? microphone.start() : microphone.stop()
        settings.downloads && awake ? downloads.start() : downloads.stop()
        settings.opensOnDrag && awake ? drag.start() : drag.stop()
        settings.hidesInFullscreen ? fullscreen.start() : fullscreen.stop()
        expose.mayMeetFullscreen = settings.hidesInFullscreen
        awake ? expose.start() : expose.stop()
        settings.siriDocking && awake ? docking.start() : docking.stop()
        settings.menuBarBridge && awake ? bridge.start() : bridge.stop()
        hud.apply(volume: settings.volumeHUD && awake, brightness: settings.brightnessHUD && awake,
                  battery: settings.batteryHUD && awake, bluetooth: settings.bluetoothHUD && awake)
    }

    /// A paused track stays for 20 seconds, then the island returns to rest.
    private func mediaChanged() {
        pausedMedia?.cancel()
        guard let item = media.nowPlaying else { activities.set(nil, for: .media); return }
        let activity = Activity(kind: .media, title: item.title, isPaused: !item.isPlaying)
        if item.isPlaying { activities.set(activity, for: .media); return }
        guard activities.activities.contains(where: { $0.kind == .media }) else { return }
        activities.set(activity, for: .media)
        pausedMedia = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { self?.activities.set(nil, for: .media) }
        }
    }

    func shelfDrag(active: Bool) {
        for window in windows.values where window.machine.state.isExpanded {
            active ? window.dragBegan(opensShelf: false) : window.dragEnded()
        }
    }

    #if DEBUG
    func loadPreview(ongoing: [Activity]) { self.ongoing = ongoing }

    /// `-hold home|shelf|siri|media|cycle` pins a state for resource measurements.
    func hold(_ name: String) {
        let machines = windows.values.map(\.machine)
        switch name {
        case "home": machines.forEach { $0.expand(.home) }
        case "calendar": machines.forEach { $0.expand(.calendar) }
        case "agents": machines.forEach { $0.expand(.agents) }
        case "reminders": machines.forEach { $0.expand(.reminders) }
        case "shelf": machines.forEach { $0.expand(.shelf) }
        case "siri": machines.forEach { $0.dock(aura: true) }
        case "media": activities.set(Activity(kind: .media, title: "Sample"), for: .media)
        case "expose": Task { await ExposeProbe.run(expose) { [weak self] in self?.windows.values.first.map { $0.isHidden ? "hidden" : $0.machine.isTucked ? "tucked" : "shown" }.map { "\($0), covered \(self?.fullscreen.covered.count ?? -1)" } ?? "none" } }
        case "drag": Task { await DragProbe.run(shelf: shelf) { machines.map { "\($0.state)" + ($0.isTucked ? ", tucked" : "") }.joined() + (self.dropZone.map { ", over \($0)" } ?? "") } }
        case "keys": Task { await KeyProbe.run({ self.hud.setKeys($0) }) { self.hud.levels } }
        case "timer": Task { await probeTimer() }
        case "dock": Task { await DockProbe.run { machines.map { $0.state == .siriAura ? "aura" : "-" }.joined(separator: ",") } }
        case "cycle": Task { await FrameProbe.run(machines) }
        default: break
        }
        // What is really on screen: live activities can appear during a measurement.
        Task {
            try? await Task.sleep(for: .seconds(8))
            print("state", machines.first.map { String(describing: $0.state).prefix(90) } ?? "none")
            fflush(stdout)
        }
    }

    /// Lets a one second timer ring once.
    private func probeTimer() async {
        setlinebuf(stdout)
        let clock = ContinuousClock()
        for _ in 0..<2 {
            let trackpads = TrackpadActuator(), start = clock.now
            let count = await trackpads.open()
            print("TIMER opened", count, "trackpads in", clock.now - start, "accepted", await trackpads.pulse(.alarm))
        }
        timer.start(seconds: 1)
        try? await clock.sleep(for: .milliseconds(2_300))
        print("TIMER finished", timer.isFinished, "playing", alarm.isPlaying)
        try? await clock.sleep(for: .seconds(1))
        timer.cancel()
        print("TIMER stopped", !timer.isActive, "playing", alarm.isPlaying)
        fflush(stdout)
    }
    #endif

    // MARK: Displays

    private func updateWindows() {
        var screens = NSScreen.screens.filter { screen in
            switch settings.displayMode {
            case .all: true
            case .main: screen == NSScreen.screens.first
            case .notched: screen.safeAreaInsets.top > 0
            }
        }
        // Muted with the lid closed: the way to unmute must not go away with the built-in display.
        if screens.isEmpty, microphone.isMuted { screens = Array(NSScreen.screens.prefix(1)) }
        var wanted: Set<CGDirectDisplayID> = []
        for screen in screens {
            guard let id = screen.displayID else { continue }
            wanted.insert(id)
            let geometry = NotchGeometry(screen: screen, externalStyle: settings.externalStyle)
            if let window = windows[id] { window.update(geometry: geometry); continue }
            let window = NotchWindowController(displayID: id, geometry: geometry, services: self)
            window.machine.setActivities(activities.activities)
            windows[id] = window
        }
        for id in windows.keys where !wanted.contains(id) { windows.removeValue(forKey: id)?.close() }
        updateVisibility()
    }

    private func updateVisibility() {
        // A ringing timer and the mute button of a call have to be reachable, even in full screen.
        let isNeeded = timer.isFinished || microphone.isInCall || microphone.isMuted
        for (id, window) in windows {
            // Spread out windows are small, so what covers a display is only known again afterwards.
            if !expose.isOpen { window.setHidden(settings.hidesInFullscreen && !isNeeded && fullscreen.covered.contains(id)) }
            window.setSpread(expose.isOpen)
        }
    }

    /// Opening the app while it runs opens the notch on the display with the pointer.
    func reveal(on screen: NSScreen? = PopupScreen.clicked) {
        (screen?.displayID.flatMap { windows[$0] } ?? windows.values.first)?.reveal()
    }

    // MARK: Windows

    func showSettings() {
        if settingsWindow == nil { settingsWindow = SettingsWindow(services: self) { [weak self] in self?.settingsWindow = nil } }
        settingsWindow?.show(on: PopupScreen.clicked)
    }
}
