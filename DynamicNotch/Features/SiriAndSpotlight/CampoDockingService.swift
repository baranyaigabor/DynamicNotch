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
    private var watch: Task<Void, Never>?
    private var dock: Dock?
    private var dockedPID: pid_t?
    private var fade = PanelFade()
    /// Siri draws inside its display wide canvas right now.
    private var isCanvas = false
    private var slide: Task<Void, Never>?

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
        watch?.cancel()
        slide?.cancel()
        fade = PanelFade()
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

    /// Now, then once per frame while the panel comes, goes or changes its size. Closing by
    /// shortcut sends no event of its own, only the window fades out. Ends with the animation.
    private func evaluateSoon(_ pid: pid_t, _ showsAura: Bool) {
        evaluate(pid, showsAura)
        watch?.cancel()
        watch = Task { [weak self] in
            let started = ContinuousClock.now
            var last = Self.opacity(of: pid)
            while let self, ContinuousClock.now - started < .milliseconds(300) || (self.isCanvas && last != nil) {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled else { return }
                let opacity = Self.opacity(of: pid), wasFading = self.fade.isFading
                if let opacity { self.fade.add(opacity) }
                if (opacity == nil) != (last == nil) || self.fade.isFading != wasFading { self.evaluate(pid, showsAura) }
                last = opacity
            }
            self?.evaluate(pid, showsAura)
        }
    }

    private func evaluate(_ pid: pid_t, _ showsAura: Bool) {
        guard let observer = observers[pid], dockedPID == nil || dockedPID == pid else { return }
        // Accessibility reports a resize before the window list does, so geometry comes
        // from there. Only visibility needs the window list: a hidden panel stays alive.
        // Displays without a notch are left alone: Siri stays where macOS or the user put it.
        guard let opacity = Self.opacity(of: pid), let window = Self.floatingWindow(of: observer.application), let frame = window.frame,
              let display = Self.display(containing: frame), let surfaceBottom = surfaceBottom?(display.id) else {
            slide?.cancel()
            fade = PanelFade()
            isCanvas = false
            if dockedPID == pid { update(nil, pid: nil) }
            return
        }
        isCanvas = Self.isCanvas(frame, display: display.bounds)
        fade.add(opacity)
        update(fade.isFading ? nil : Dock(displayID: display.id, showsAura: showsAura), pid: pid)
        // Siri animates inside a transparent window as wide as the display: while it opens,
        // whenever the panel changes its size, and while it closes. That one never moves.
        guard !isCanvas, !fade.isFading else { slide?.cancel(); return }
        let target = Self.dockedOrigin(panel: frame.size, display: display.bounds, surfaceBottom: surfaceBottom)
        if hypot(frame.minX - target.x, frame.minY - target.y) > 1 { move(window, from: frame, to: target) }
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

    /// Nil while the process shows no panel.
    private static func opacity(of pid: pid_t) -> Double? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let panel = windows.first { $0[kCGWindowOwnerPID as String] as? pid_t == pid && ($0[kCGWindowLayer as String] as? Int ?? 0) > 0 }
        return panel.map { $0[kCGWindowAlpha as String] as? Double ?? 1 }
    }

    private func update(_ new: Dock?, pid: pid_t?) {
        dockedPID = pid
        guard new != dock else { return }
        dock = new
        new == nil ? stopWatchingInput() : watchInput()
        onChange?(new)
    }

    /// Escape or a click elsewhere can dismiss the panel without a reliable AX event.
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

/// Tells from the opacity of the panel whether it is on its way out. Resizing keeps it opaque,
/// so clearing the text with Escape does not count as closing.
struct PanelFade {
    private static let tolerance = 0.05
    private(set) var isFading = false
    /// Highest value while the panel is shown, lowest while it fades.
    private var extreme = 0.0

    mutating func add(_ opacity: Double) {
        extreme = isFading ? min(extreme, opacity) : max(extreme, opacity)
        guard abs(opacity - extreme) > Self.tolerance else { return }
        isFading.toggle()
        extreme = opacity
    }
}
