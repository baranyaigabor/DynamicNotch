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
    @ObservationIgnored let bridge = MenuBarAXBridge()
    @ObservationIgnored private let activities = LiveActivityManager()
    @ObservationIgnored private let hud = SystemHUDMonitor()
    @ObservationIgnored private let privacy = PrivacyMonitor()
    @ObservationIgnored private let downloads = DownloadMonitor()
    @ObservationIgnored private let docking = CampoDockingService()
    @ObservationIgnored private let drag = DragMonitor()
    @ObservationIgnored private let fullscreen = FullscreenMonitor()
    @ObservationIgnored private var windows: [CGDirectDisplayID: NotchWindowController] = [:]
    @ObservationIgnored private var pausedMedia: Task<Void, Never>?
    @ObservationIgnored private var utilityWindows: [String: UtilityWindow] = [:]

    init(settings: AppSettings = AppSettings(), shelf: ShelfStore = ShelfStore()) {
        self.settings = settings
        self.shelf = shelf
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
        if !settings.onboardingDone { showOnboarding() }
    }

    func stop() { media.stop() }

    private func connect() {
        settings.onChange = { [weak self] in self?.apply() }
        power.onChange = { [weak self] in self?.apply() }
        activities.onChange = { [weak self] list in self?.windows.values.forEach { $0.machine.setActivities(list) } }
        media.onChange = { [weak self] in self?.mediaChanged() }
        timer.onChange = { [weak self] in self?.activities.set($0, for: .timer) }
        privacy.onChange = { [weak self] kind, activity in self?.activities.set(activity, for: kind) }
        downloads.onChange = { [weak self] in self?.activities.set($0, for: .download) }
        bridge.onChange = { [weak self] in self?.activities.set($0, for: .bridged) }
        calendar.onMeeting = { [weak self] event in
            self?.activities.set(event.map { Activity(kind: .meeting, title: $0.title, endsAt: $0.start, url: $0.meetingURL) }, for: .meeting)
        }
        hud.onEvent = { [weak self] type in self?.windows.values.forEach { $0.machine.present(type) } }
        drag.onBegan = { [weak self] in
            guard let self, let id = NSScreen.containing(NSEvent.mouseLocation)?.displayID else { return }
            self.windows[id]?.dragBegan(opensShelf: true)
        }
        drag.onEnded = { [weak self] in self?.windows.values.forEach { $0.dragEnded() } }
        fullscreen.onChange = { [weak self] _ in self?.updateVisibility() }
        docking.surfaceBottom = { [weak self] id in
            self?.windows[id].map { $0.machine.geometry.topGap + $0.machine.geometry.size(for: .siriAura).height }
        }
        docking.onChange = { [weak self] dock in
            guard let self else { return }
            for (id, window) in self.windows {
                if let dock, dock.displayID == id { window.machine.dock(width: dock.width, aura: dock.showsAura && self.settings.siriAura) } else { window.machine.undock() }
            }
        }
    }

    /// Idempotent: called for every settings, lock and permission change.
    private func apply() {
        updateWindows()
        let awake = !power.isSuspended, ready = settings.onboardingDone && awake
        settings.media && awake ? media.start() : media.stop()
        media.checksLyrics = settings.lyricsStatus
        calendar.announcesMeetings = settings.meetingCountdown
        settings.calendar ? calendar.start() : calendar.stop()
        if awake { calendar.refresh() }
        settings.privacyIndicators && awake ? privacy.start() : privacy.stop()
        settings.downloads && ready ? downloads.start() : downloads.stop()
        settings.opensOnDrag && awake ? drag.start() : drag.stop()
        settings.hidesInFullscreen ? fullscreen.start() : fullscreen.stop()
        settings.siriDocking && awake ? docking.start() : docking.stop()
        settings.menuBarBridge && awake ? bridge.start() : bridge.stop()
        hud.apply(volume: settings.volumeHUD && awake, brightness: settings.brightnessHUD && awake,
                  battery: settings.batteryHUD && awake, bluetooth: settings.bluetoothHUD && ready)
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
    /// `-hold home|shelf|siri|media|cycle` pins a state for resource measurements.
    func hold(_ name: String) {
        let machines = windows.values.map(\.machine)
        switch name {
        case "home": machines.forEach { $0.expand(.home) }
        case "shelf": machines.forEach { $0.expand(.shelf) }
        case "siri": machines.forEach { $0.dock(width: 520, aura: true) }
        case "media": activities.set(Activity(kind: .media, title: "Sample"), for: .media)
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
    #endif

    // MARK: Displays

    private func updateWindows() {
        let screens = NSScreen.screens.filter { screen in
            switch settings.displayMode {
            case .all: true
            case .main: screen == NSScreen.screens.first
            case .notched: screen.safeAreaInsets.top > 0
            }
        }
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
        for (id, window) in windows { window.setHidden(settings.hidesInFullscreen && fullscreen.covered.contains(id)) }
    }

    // MARK: Windows

    func showSettings() { show("Settings", SettingsView()) }

    func showOnboarding() {
        show("Welcome to DynamicNotch", OnboardingView { [weak self] in
            self?.settings.onboardingDone = true
            self?.utilityWindows["Welcome to DynamicNotch"]?.close()
        })
    }

    private func show(_ title: String, _ view: some View) {
        if utilityWindows[title] == nil {
            utilityWindows[title] = UtilityWindow(title: title, view: AnyView(view.environment(self))) { [weak self] in
                self?.utilityWindows[title] = nil
            }
        }
        utilityWindows[title]?.show()
    }
}

/// Created on demand and released on close, so settings cost nothing while hidden.
@MainActor
private final class UtilityWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let onClose: () -> Void

    init(title: String, view: AnyView, onClose: @escaping () -> Void) {
        window = NSWindow(contentViewController: NSHostingController(rootView: view))
        self.onClose = onClose
        super.init()
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
    }

    func show() { NSApp.activate(); window.makeKeyAndOrderFront(nil) }
    func close() { window.close() }

    func windowWillClose(_ notification: Notification) {
        // Let AppKit finish closing before the controller goes away.
        DispatchQueue.main.async { [self] in window.contentViewController = nil; onClose() }
    }
}
