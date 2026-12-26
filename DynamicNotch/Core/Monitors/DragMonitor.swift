import AppKit

/// Notices a file being dragged to the notch. Listens to `.leftMouseDragged` only and
/// looks at the pasteboard once per drag session.
@MainActor
final class DragMonitor {
    /// Whether the pointer has come close enough to a notch to mean it.
    var isNear: (() -> Bool)?
    var onBegan: (() -> Void)?
    var onEnded: (() -> Void)?
    private var dragToken: Any?
    private var upToken: Any?
    private var lastChange = 0
    private var hasBegun = false

    func start() {
        guard dragToken == nil else { return }
        lastChange = NSPasteboard(name: .drag).changeCount
        dragToken = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in self?.dragged() }
    }

    func stop() {
        if let dragToken { NSEvent.removeMonitor(dragToken) }
        dragToken = nil
        finish()
    }

    private func dragged() {
        let pasteboard = NSPasteboard(name: .drag)
        guard pasteboard.changeCount != lastChange else { return approach() }
        lastChange = pasteboard.changeCount
        guard upToken == nil, pasteboard.types?.contains(.fileURL) == true else { return }
        // Lives only as long as this drag.
        upToken = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.finish() }
        approach()
    }

    /// Most files are dragged somewhere else, so nothing opens before the notch is the likely target.
    private func approach() {
        guard upToken != nil, !hasBegun, isNear?() == true else { return }
        hasBegun = true
        onBegan?()
    }

    private func finish() {
        guard let upToken else { return }
        NSEvent.removeMonitor(upToken)
        self.upToken = nil
        guard hasBegun else { return }
        hasBegun = false
        onEnded?()
    }
}
