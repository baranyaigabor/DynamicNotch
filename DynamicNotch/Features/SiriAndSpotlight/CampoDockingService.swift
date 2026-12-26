import AppKit
import ApplicationServices

/// Finds the Siri AI / Spotlight panel and docks it below the notch.
@MainActor
final class CampoDockingService {
    struct Dock: Equatable {
        let displayID: CGDirectDisplayID
        /// Classic Spotlight is a plain search field, so only Siri gets the aura.
        let showsAura: Bool
    }

    #if DEBUG
    static var trace: ((String) -> Void)?
    #endif
    static let campo = "com.apple.campo"
    static let targets = [campo, "com.apple.Siri", "com.apple.Spotlight"]

    var onChange: ((Dock?) -> Void)?
    /// Bottom edge of the docked surface, measured from the top of the display.
    var surfaceBottom: ((CGDirectDisplayID) -> CGFloat?)?

    private var observers: [pid_t: AccessibilityObserver] = [:]
    private var workspaceTokens: [NSObjectProtocol] = []
    private var inputToken: Any?
    private var recheck: Task<Void, Never>?
    private var dock: Dock?
    private var dockedPID: pid_t?
    private var phase = Phase.closed
    private var slide: Task<Void, Never>?
    /// Where the docked panel is, in screen coordinates with the origin at the top left.
    private var panelFrame = CGRect.zero
    private var dismissedAt = Date.distantPast

    func start() {
        guard workspaceTokens.isEmpty, AXIsProcessTrusted() else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.attach() }
            })
        }
        attach()
    }

    func stop() {
        workspaceTokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        workspaceTokens = []
        observers = [:]
        recheck?.cancel()
        slide?.cancel()
        phase = .closed
        update(nil, pid: nil)
    }

    private func attach() {
        let applications = Self.targets.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
        let alive = Set(applications.map(\.processIdentifier))
        observers = observers.filter { alive.contains($0.key) }
        if let dockedPID, !alive.contains(dockedPID) { update(nil, pid: nil) }
        for application in applications where observers[application.processIdentifier] == nil {
            let pid = application.processIdentifier, showsAura = application.bundleIdentifier != "com.apple.Spotlight"
            guard let observer = AccessibilityObserver(pid: pid, handler: { [weak self] _ in self?.evaluateSoon(pid, showsAura) }) else { continue }
            observer.observe([kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXResizedNotification,
                              kAXUIElementDestroyedNotification, kAXApplicationHiddenNotification,
                              kAXApplicationDeactivatedNotification])
            observers[pid] = observer
        }
    }

    /// Once now, once after the panel's own animation. The panel is ordered out
    /// instead of destroyed, so its visibility is only final a moment later.
    private func evaluateSoon(_ pid: pid_t, _ showsAura: Bool) {
        evaluate(pid, showsAura)
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { self?.evaluate(pid, showsAura) }
        }
    }

    private func evaluate(_ pid: pid_t, _ showsAura: Bool) {
        guard let observer = observers[pid], dockedPID == nil || dockedPID == pid else { return }
        // Accessibility reports a resize before the window list does, so geometry comes
        // from there. Only visibility needs the window list: a hidden panel stays alive.
        // Displays without a notch are left alone: Siri stays where macOS or the user put it.
        guard let window = Self.floatingWindow(of: observer.application), Self.isVisible(pid), let frame = window.frame,
              let display = Self.display(containing: frame), let surfaceBottom = surfaceBottom?(display.id) else {
            slide?.cancel()
            phase = .closed
            if dockedPID == pid { update(nil, pid: nil) }
            return
        }
        let isCanvas = Self.isCanvas(frame, display: display.bounds)
        phase = Self.nextPhase(phase, isCanvas: isCanvas, isDismissed: Date.now.timeIntervalSince(dismissedAt) < 1)
        if isCanvas { slide?.cancel() }
        switch phase {
        case .closed, .closing:
            update(nil, pid: nil)
        case .opening, .resizing:
            update(Dock(displayID: display.id, showsAura: showsAura), pid: pid)
        case .open:
            update(Dock(displayID: display.id, showsAura: showsAura), pid: pid)
            let target = Self.dockedOrigin(panel: frame.size, display: display.bounds, surfaceBottom: surfaceBottom)
            panelFrame = CGRect(origin: target, size: frame.size)
            if hypot(frame.minX - target.x, frame.minY - target.y) > 1 { move(window, from: frame, to: target) }
        }
    }

    /// A short slide instead of a jump. It ends at once when Siri changes its window meanwhile:
    /// moving the canvas would shift everything Siri draws and where it opens next.
    private func move(_ window: AXUIElement, from start: CGRect, to target: CGPoint) {
        slide?.cancel()
        slide = Task {
            let steps = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 10
            for step in 1...steps {
                guard !Task.isCancelled, window.frame?.size == start.size else { return }
                let point = Self.slidePoint(from: start.origin, to: target, progress: Double(step) / Double(steps))
                #if DEBUG
                Self.trace?("MOVE \(Int(start.width))x\(Int(start.height)) to \(point)")
                #endif
                window.move(to: point)
                try? await Task.sleep(for: .milliseconds(12))
            }
        }
    }

    /// Fast at first, gentle at the end.
    nonisolated static func slidePoint(from start: CGPoint, to target: CGPoint, progress: Double) -> CGPoint {
        let eased = 1 - pow(1 - min(max(progress, 0), 1), 3)
        return CGPoint(x: (start.x + (target.x - start.x) * eased).rounded(), y: (start.y + (target.y - start.y) * eased).rounded())
    }

    enum Phase { case closed, opening, open, resizing, closing }

    /// Siri animates inside a transparent window as wide as the display: while it opens,
    /// whenever the panel changes its size, and while it closes. Only the user's own
    /// Escape or click elsewhere tells the last two apart.
    nonisolated static func nextPhase(_ phase: Phase, isCanvas: Bool, isDismissed: Bool) -> Phase {
        guard isCanvas else { return .open }
        if phase == .closing || isDismissed { return .closing }
        switch phase {
        case .closed, .opening: return .opening
        default: return .resizing
        }
    }

    nonisolated static func isCanvas(_ frame: CGRect, display: CGRect) -> Bool { frame.width > display.width * 0.8 }

    private static func display(containing frame: CGRect) -> (id: CGDirectDisplayID, bounds: CGRect)? {
        NSScreen.screens.compactMap(\.displayID).map { ($0, CGDisplayBounds($0)) }.first { $0.1.contains(CGPoint(x: frame.midX, y: frame.midY)) }
    }

    nonisolated static func dockedOrigin(panel: CGSize, display: CGRect, surfaceBottom: CGFloat) -> CGPoint {
        CGPoint(x: (display.midX - panel.width / 2).rounded(), y: (display.minY + surfaceBottom + 8).rounded())
    }

    /// The regular Siri AI app window is a standard window and stays where it is.
    private static func floatingWindow(of application: AXUIElement) -> AXUIElement? {
        application.elements(kAXWindowsAttribute).first { $0.string(kAXSubroleAttribute) != kAXStandardWindowSubrole }
    }

    private static func isVisible(_ pid: pid_t) -> Bool {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.contains { $0[kCGWindowOwnerPID as String] as? pid_t == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
    }

    private func update(_ new: Dock?, pid: pid_t?) {
        dockedPID = pid
        guard new != dock else { return }
        dock = new
        new == nil ? stopWatchingInput() : watchInput()
        onChange?(new)
    }

    /// Escape or a click elsewhere dismisses the panel without a reliable AX event.
    /// The monitor exists only while something is docked.
    private func watchInput() {
        guard inputToken == nil else { return }
        // The shortcut that opened the panel does not count.
        dismissedAt = .distantPast
        inputToken = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            guard let self, let pid = self.dockedPID, event.type == .leftMouseDown || [53, 36, 49].contains(event.keyCode) else { return }
            let point = event.cgEvent?.location ?? .zero
            if event.type == .leftMouseDown ? !self.panelFrame.contains(point) : event.keyCode == 53 || (event.keyCode == 49 && !event.modifierFlags.isDisjoint(with: [.command, .option, .control])) {
                self.dismissedAt = .now
            }
            self.evaluateSoon(pid, self.dock?.showsAura ?? true)
        }
    }

    private func stopWatchingInput() {
        if let inputToken { NSEvent.removeMonitor(inputToken) }
        inputToken = nil
    }
}
