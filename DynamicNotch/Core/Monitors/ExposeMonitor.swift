import AppKit

/// Knows when Mission Control or the windows of one app are spread out. WindowManager then covers each
/// display with a window of its own, and the window server tells when windows come and go. There is no
/// public API for this. Without the symbols, or if that window changes, the notch just stays where it is.
///
/// That window goes only after everything is back in place, half a second late. Two hints come at the first
/// movement of the fingers: the swipe itself, and the window server announcing that it rearranges a desktop.
/// Together they are acted on at once, and the window has the last word.
@MainActor
final class ExposeMonitor {
    /// True as it starts to open, false as the windows start to go back.
    var onChange: ((Bool) -> Void)?
    /// The notch has to stay away from full screens. Then only a swipe back to where it was opened is
    /// sure enough to go by, anything else may lead into one.
    var mayMeetFullscreen = false
    private(set) var isOpen = false
    private var isRunning = false
    private var covers: Set<CGWindowID> = []
    private var closing: Task<Void, Never>?

    /// What the hints say, until the window confirms it or the time is up.
    private var guess: Bool?
    private var guessing: Task<Void, Never>?
    private var swipe = Swipe()
    private var lastRearranged = Date.distantPast, lastSpace = Date.distantPast, opened = Date.distantPast
    private var tap: CFMachPort?
    private var spaceToken: NSObjectProtocol?

    /// Up or down with three or four fingers.
    private struct Swipe { var began = Date.distantPast; var isActive = false; var isSpent = true }
    enum SwipePhase: Int64 { case began = 1, changed = 2, ended = 4, cancelled = 8 }

    private static let layer = 19
    private static let appeared: UInt32 = 1325, vanished: UInt32 = 1326, rearranged: UInt32 = 1508

    /// What the window server sends along: the space and the window.
    private struct Payload { var space: UInt64; var window: UInt32 }
    private typealias Callback = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
    private typealias Register = @convention(c) (Int32, Callback, UInt32, UnsafeMutableRawPointer?) -> Int32
    private typealias Connection = @convention(c) () -> Int32

    private static weak var current: ExposeMonitor?
    private static let callback: Callback = { event, data, length, _, _ in
        if event == ExposeMonitor.rearranged {
            DispatchQueue.main.async { MainActor.assumeIsolated { ExposeMonitor.current?.rearranges() } }
            return
        }
        guard let data, length >= 12 else { return }
        let window = data.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
        DispatchQueue.main.async { MainActor.assumeIsolated { ExposeMonitor.current?.changed(window, appeared: event == ExposeMonitor.appeared) } }
    }

    /// Registered once and kept: the events are rare, and there is one monitor.
    private static let isRegistered: Bool = {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let main = dlsym(handle, "SLSMainConnectionID"), let register = dlsym(handle, "SLSRegisterConnectionNotifyProc") else { return false }
        let connection = unsafeBitCast(main, to: Connection.self)(), add = unsafeBitCast(register, to: Register.self)
        return [appeared, vanished, rearranged].allSatisfy { add(connection, callback, $0, nil) == 0 }
    }()

    /// Called again when access is granted.
    func start() {
        guard Self.isRegistered else { return }
        startTap()
        guard !isRunning else { return }
        isRunning = true
        Self.current = self
        spaceToken = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanged() }
        }
        // It may be open already.
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        covers = Set(windows.filter(Self.isCover).compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        update()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        if let spaceToken { NSWorkspace.shared.notificationCenter.removeObserver(spaceToken) }
        spaceToken = nil
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        guessing?.cancel()
        guess = nil
        swipe = Swipe()
        covers = []
        update()
    }

    #if DEBUG
    /// For tests: nothing is registered, the signals come by hand.
    func startByHand() { isRunning = true }
    #endif

    /// Only listens, and only to swipes that macOS itself acts on. Needs Accessibility access; without it
    /// opening is noticed a few hundredths of a second later.
    private func startTap() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<ExposeMonitor>.fromOpaque(context).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { if let tap = owner.tap { CGEvent.tapEnable(tap: tap, enable: true) } }
                return Unmanaged.passUnretained(event)
            }
            // 123 is the direction, 2 means up or down. 132 is the phase.
            if event.getIntegerValueField(CGEventField(rawValue: 123)!) == 2, let phase = SwipePhase(rawValue: event.getIntegerValueField(CGEventField(rawValue: 132)!)) {
                MainActor.assumeIsolated { owner.swiped(phase) }
            }
            return Unmanaged.passUnretained(event)
        }
        // 30 are swipes between desktops, to Mission Control and to the windows of an app.
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: 1 << 30,
                                          callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        self.tap = tap
    }

    // MARK: Hints

    func swiped(_ phase: SwipePhase) {
        switch phase {
        case .began:
            swipe = Swipe(began: .now, isActive: true, isSpent: false)
            // The other hint may have been first.
            if Date.now.timeIntervalSince(lastRearranged) < 0.05 { followSwipe() }
        case .changed: break
        case .ended, .cancelled:
            swipe.isActive = false
            if guess != nil { awaitWindow() }
        }
    }

    func rearranges() {
        guard isRunning else { return }
        lastRearranged = .now
        let isSwipe = swipe.isActive || Date.now.timeIntervalSince(swipe.began) < 0.25
        if isSwipe { return followSwipe() }
        // By key or click. Changing desktops in Mission Control looks the same but for the notice that follows.
        guard !covers.isEmpty, guess == nil, !mayMeetFullscreen, Date.now.timeIntervalSince(opened) > 0.3 else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(30))
            guard let self, self.isOpen, self.guess == nil, !self.covers.isEmpty, Date.now.timeIntervalSince(self.lastSpace) > 0.1 else { return }
            self.assume(false)
        }
    }

    func spaceChanged() { lastSpace = .now }

    /// One swipe opens or closes once, however far back and forth the fingers go.
    private func followSwipe() {
        guard isRunning, !swipe.isSpent else { return }
        swipe.isSpent = true
        if isOpen, mayMeetFullscreen, lastSpace > opened.addingTimeInterval(-0.3) { return }
        assume(!isOpen)
    }

    private func assume(_ open: Bool) {
        guess = open
        set(open)
        awaitWindow()
    }

    /// A swipe that is taken back leaves everything as it was.
    private func awaitWindow() {
        guessing?.cancel()
        guessing = Task { [weak self] in
            repeat { try? await Task.sleep(for: .milliseconds(900)) } while !Task.isCancelled && self?.swipe.isActive == true
            guard !Task.isCancelled, let self else { return }
            self.guess = nil
            self.set(!self.covers.isEmpty)
        }
    }

    // MARK: The window

    private func changed(_ window: CGWindowID, appeared: Bool) {
        guard isRunning else { return }
        if appeared {
            // Asks about this one window only, so that new windows of other apps cost next to nothing.
            let ids = [UnsafeRawPointer(bitPattern: UInt(window))]
            let list = ids.withUnsafeBufferPointer { CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), 1, nil) }
            guard let info = (CGWindowListCreateDescriptionFromArray(list) as? [[String: Any]])?.first, Self.isCover(info) else { return }
            cover(window, isThere: true)
        } else if covers.contains(window) {
            cover(window, isThere: false)
        }
    }

    func cover(_ window: CGWindowID, isThere: Bool) {
        if isThere { covers.insert(window) } else { covers.remove(window) }
        if isThere || (covers.isEmpty && guess == false) { guessing?.cancel(); guess = nil }
        update()
    }

    private func update() {
        closing?.cancel()
        if !covers.isEmpty { return set(true) }
        guard isRunning else { return set(false) }
        // Coming from a full screen the first window is replaced at once by another.
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            if !Task.isCancelled, let self, self.guess == nil { self.set(false) }
        }
    }

    private func set(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        if open { opened = .now }
        onChange?(open)
    }

    /// The whole display, so that previews for tiling a window do not count.
    private static func isCover(_ info: [String: Any]) -> Bool {
        guard info[kCGWindowLayer as String] as? Int == layer, info[kCGWindowOwnerName as String] as? String == "WindowManager",
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return false }
        return NSScreen.screens.compactMap(\.displayID).contains { CGDisplayBounds($0).insetBy(dx: 1, dy: 1).intersection(bounds) == CGDisplayBounds($0).insetBy(dx: 1, dy: 1) }
    }
}
