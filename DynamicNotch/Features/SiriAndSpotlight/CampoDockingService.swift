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
        guard let observer = observers[pid] else { return }
        let panel = Self.visiblePanel(of: pid)
        guard let panel, let window = Self.window(of: observer.application, matching: panel),
              let screen = NSScreen.screens.first(where: { $0.displayID.map { CGDisplayBounds($0).contains(CGPoint(x: panel.midX, y: panel.midY)) } ?? false }),
              let displayID = screen.displayID else {
            if dockedPID == pid { update(nil, pid: nil) }
            return
        }
        update(Dock(displayID: displayID, width: panel.width, showsAura: showsAura), pid: pid)
        let display = CGDisplayBounds(displayID)
        let target = Self.dockedOrigin(panel: panel.size, display: display, surfaceBottom: surfaceBottom?(displayID) ?? 0)
        if hypot(panel.minX - target.x, panel.minY - target.y) > 1 { window.move(to: target) }
    }

    nonisolated static func dockedOrigin(panel: CGSize, display: CGRect, surfaceBottom: CGFloat) -> CGPoint {
        CGPoint(x: (display.midX - panel.width / 2).rounded(), y: (display.minY + surfaceBottom + 8).rounded())
    }

    /// Floating panels only (layer > 0): the regular Siri AI app window stays where it is.
    private static func visiblePanel(of pid: pid_t) -> CGRect? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.lazy.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, (info[kCGWindowLayer as String] as? Int ?? 0) > 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 0) > 0.05,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width >= 200, rect.height >= 40 else { return nil }
            return rect
        }.first
    }

    private static func window(of application: AXUIElement, matching rect: CGRect) -> AXUIElement? {
        let candidates = application.elements(kAXWindowsAttribute) + [application.element(kAXFocusedWindowAttribute)].compactMap(\.self)
        return candidates.first { window in
            guard let size = window.size else { return false }
            return abs(size.width - rect.width) < 2 && abs(size.height - rect.height) < 2
        }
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
