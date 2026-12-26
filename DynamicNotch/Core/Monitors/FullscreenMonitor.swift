import AppKit

/// Knows which displays are covered by a full-screen window.
@MainActor
final class FullscreenMonitor {
    var onChange: ((Set<CGDirectDisplayID>) -> Void)?
    private(set) var covered: Set<CGDirectDisplayID> = []
    private var tokens: [NSObjectProtocol] = []
    private var recheck: Task<Void, Never>?

    func start() {
        guard tokens.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.spaceChanged() }
            })
        }
        evaluate()
    }

    func stop() {
        tokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        tokens = []
        recheck?.cancel()
        if !covered.isEmpty { covered = []; onChange?([]) }
    }

    /// Games resize their window shortly after activation, hence one delayed second look.
    private func spaceChanged() {
        evaluate()
        recheck?.cancel()
        recheck = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { self?.evaluate() }
        }
    }

    /// Looks right now, for a moment at which the answer decides something.
    func refresh() { if !tokens.isEmpty { evaluate() } }

    private func evaluate() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let bounds: [CGRect] = windows.compactMap {
            guard $0[kCGWindowLayer as String] as? Int == 0,
                  $0[kCGWindowOwnerPID as String] as? Int32 != ownPID,
                  let dict = $0[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: dict)
        }
        var result: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            guard let id = screen.displayID else { continue }
            let display = CGDisplayBounds(id)
            if bounds.contains(where: { Self.covers($0, display: display, notch: screen.safeAreaInsets.top) }) { result.insert(id) }
        }
        guard result != covered else { return }
        covered = result
        onChange?(result)
    }

    /// Full-screen windows on a notched display may start below the camera housing.
    nonisolated static func covers(_ window: CGRect, display: CGRect, notch: CGFloat) -> Bool {
        abs(window.minX - display.minX) < 1 && abs(window.width - display.width) < 1
            && abs(window.maxY - display.maxY) < 1 && window.height >= display.height - notch - 1
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    static func containing(_ point: CGPoint) -> NSScreen? { screens.first { $0.frame.contains(point) } }
}
