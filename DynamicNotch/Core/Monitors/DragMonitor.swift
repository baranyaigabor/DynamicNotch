import AppKit

/// Detects the start of a file drag anywhere on the system. Listens to
/// `.leftMouseDragged` only and looks at the pasteboard once per drag session.
@MainActor
final class DragMonitor {
    var onBegan: (() -> Void)?
    var onEnded: (() -> Void)?
    private var dragToken: Any?
    private var upToken: Any?
    private var lastChange = 0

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
        guard pasteboard.changeCount != lastChange else { return }
        lastChange = pasteboard.changeCount
        guard upToken == nil, pasteboard.types?.contains(.fileURL) == true else { return }
        // Lives only as long as this drag.
        upToken = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.finish() }
        onBegan?()
    }

    private func finish() {
        guard let upToken else { return }
        NSEvent.removeMonitor(upToken)
        self.upToken = nil
        onEnded?()
    }
}
