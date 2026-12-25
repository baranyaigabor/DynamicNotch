import AppKit
import ApplicationServices

/// Finds the Siri AI / Spotlight panel and docks it below the notch.
@MainActor
final class CampoDockingService {
    struct Dock: Equatable {
        let displayID: CGDirectDisplayID
        let width: CGFloat
        /// Classic Spotlight is a plain search field, so only Siri gets the aura.
        let showsAura: Bool
    }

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
    /// Last real panel width, used while the next one is still opening.
    private var panelWidth: CGFloat = 520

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
        guard let window = Self.floatingWindow(of: observer.application), Self.isVisible(pid),
              let size = window.size, let origin = window.position,
              let screen = NSScreen.screens.first(where: { $0.displayID.map { CGDisplayBounds($0).contains(CGPoint(x: origin.x + size.width / 2, y: origin.y + size.height / 2)) } ?? false }),
              let displayID = screen.displayID else {
            phase = .closed
            if dockedPID == pid { update(nil, pid: nil) }
            return
        }
        let display = CGDisplayBounds(displayID)
        phase = Self.nextPhase(phase, isCanvas: size.width > display.width * 0.8)
        switch phase {
        case .closed, .closing:
            update(nil, pid: nil)
        case .opening:
            update(Dock(displayID: displayID, width: panelWidth, showsAura: showsAura), pid: pid)
        case .open:
            panelWidth = size.width
            update(Dock(displayID: displayID, width: size.width, showsAura: showsAura), pid: pid)
            let target = Self.dockedOrigin(panel: size, display: display, surfaceBottom: surfaceBottom?(displayID) ?? 0)
            if hypot(origin.x - target.x, origin.y - target.y) > 1 { window.move(to: target) }
        }
    }

    enum Phase { case closed, opening, open, closing }

    /// Siri animates inside a transparent window as wide as the display. It shows that
    /// canvas first, shrinks to the real panel, and returns to the canvas to close.
    nonisolated static func nextPhase(_ phase: Phase, isCanvas: Bool) -> Phase {
        guard isCanvas else { return .open }
        switch phase {
        case .closed, .opening: return .opening
        case .open, .closing: return .closing
        }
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
        inputToken = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { [weak self] event in
            guard let self, let pid = self.dockedPID, event.type == .leftMouseDown || [53, 36, 49].contains(event.keyCode) else { return }
            self.evaluateSoon(pid, self.dock?.showsAura ?? true)
        }
    }

    private func stopWatchingInput() {
        if let inputToken { NSEvent.removeMonitor(inputToken) }
        inputToken = nil
    }
}
