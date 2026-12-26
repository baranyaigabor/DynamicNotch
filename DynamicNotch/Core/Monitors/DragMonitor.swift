import AppKit
import UniformTypeIdentifiers

/// Notices a file being dragged to the notch. Only the window under a drag learns what is being dragged: the
/// Dock for one keeps its files off the shared drag pasteboard. So while the button is held close to a notch,
/// an invisible window waits around it, and lies over the shelf once that is open. The notch itself cannot take
/// files: its window lives in a space of its own, and a drag only looks through the desktops.
/// For anything but files it steps aside, so that text and links still reach what is below.
@MainActor
final class DragMonitor {
    /// The surroundings of the notch the pointer is heading for.
    var area: (() -> CGRect?)?
    /// Opens the shelf and returns where it is on the display.
    var onBegan: (() -> CGRect?)?
    var onEnded: (() -> Void)?
    /// Where the files are held right now. Nil when they are not over the shelf.
    var onHover: ((ShelfZone?) -> Void)?
    var onFiles: (([URL], ShelfZone) -> Void)?
    private var dragToken: Any?
    private var upToken: Any?
    private var hasBegun = false
    private var catcher: DropCatcher?
    private var closing: Task<Void, Never>?
    private var surface: CGRect?
    /// Since when the pointer is inside without any news of a file.
    private var waiting: Date?
    private static let patience = 0.25

    func start() {
        guard dragToken == nil else { return }
        dragToken = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in self?.dragged() }
    }

    func stop() {
        if let dragToken { NSEvent.removeMonitor(dragToken) }
        dragToken = nil
        finish()
    }

    private func dragged() {
        guard upToken == nil else { return lookAside() }
        guard let area = area?() else { return }
        // Lives only as long as this drag.
        upToken = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in self?.finish() }
        closing?.cancel()
        catcher?.orderOut(nil)
        let catcher = DropCatcher()
        catcher.cover(area)
        catcher.target.onMoved = { [weak self] in self?.moved(to: $0) }
        catcher.target.onOther = { [weak self] in self?.stepAside() }
        catcher.target.onFiles = { [weak self] in self?.onFiles?($0, self?.zone(at: $1) ?? .shelf) }
        catcher.orderFrontRegardless()
        self.catcher = catcher
    }

    /// Selecting text, moving a window or dragging something of an unknown kind.
    private func lookAside() {
        guard !hasBegun, let catcher, catcher.frame.contains(NSEvent.mouseLocation) else { return waiting = nil }
        guard let waiting else { return self.waiting = .now }
        if Date.now.timeIntervalSince(waiting) > Self.patience { stepAside() }
    }

    /// For the rest of this drag.
    private func stepAside() {
        catcher?.orderOut(nil)
        catcher = nil
    }

    private func moved(to point: CGPoint?) {
        if point != nil, !hasBegun {
            hasBegun = true
            surface = onBegan?()
            if let surface { catcher?.cover(surface) }
        }
        onHover?(point.map(zone))
    }

    private func zone(at point: CGPoint) -> ShelfZone { surface.map { ShelfZone(at: point, in: $0) } ?? .shelf }

    private func finish() {
        guard let upToken else { return }
        NSEvent.removeMonitor(upToken)
        self.upToken = nil
        waiting = nil
        // The drop itself may arrive a moment after the button.
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self else { return }
            self.catcher?.orderOut(nil)
            (self.catcher, self.surface) = (nil, nil)
            self.onHover?(nil)
        }
        guard hasBegun else { return }
        hasBegun = false
        onEnded?()
    }
}

/// The two halves of the shelf.
enum ShelfZone {
    case airDrop, shelf

    static let padding: CGFloat = 16, spacing: CGFloat = 12, airDropWidth: CGFloat = 150
    static let bottomPadding: CGFloat = 14, buttonsHeight: CGFloat = 34

    /// The row of tabs belongs to the shelf: nothing is sent by letting go a little too high.
    init(at point: CGPoint, in surface: CGRect) {
        let isLeft = point.x < surface.minX + Self.padding + Self.airDropWidth + Self.spacing / 2
        self = isLeft && point.y < surface.minY + NotchGeometry.contentHeight ? .airDrop : .shelf
    }

    /// Between the row of tabs and the row of buttons.
    static func isOverFiles(_ point: CGPoint, in surface: CGRect) -> Bool {
        let content = surface.minY + bottomPadding + buttonsHeight..<surface.minY + NotchGeometry.contentHeight
        return content.contains(point.y) && ShelfZone(at: point, in: surface) == .shelf
    }
}

private final class DropCatcher: NSPanel {
    let target = DropTargetView()

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 4)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        // The window server skips what is entirely clear.
        backgroundColor = NSColor(white: 0, alpha: 0.01)
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        contentView = target
    }

    /// Reaches past the edge of the display, or a pointer pushed all the way up would be outside.
    func cover(_ area: CGRect) { setFrame(CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height + 10), display: false) }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

private final class DropTargetView: NSView {
    /// The position on the display, or nil when the files leave again.
    var onMoved: ((CGPoint?) -> Void)?
    var onFiles: (([URL], CGPoint) -> Void)?
    /// Something is dragged that is not a file.
    var onOther: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL, .URL, .string, .rtf, .html, .png, .tiff, .color, NSPasteboard.PasteboardType(UTType.data.identifier)])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// The shelf only keeps references, so nothing is ever moved.
    private func operation(_ sender: NSDraggingInfo) -> NSDragOperation {
        [.copy, .link, .generic].first { sender.draggingSourceOperationMask.contains($0) } ?? []
    }

    private func position(_ sender: NSDraggingInfo) -> CGPoint { window?.convertPoint(toScreen: sender.draggingLocation) ?? .zero }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingPasteboard.availableType(from: [.fileURL]) != nil else { onOther?(); return [] }
        onMoved?(position(sender))
        return operation(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { onMoved?(position(sender)); return operation(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { onMoved?(nil) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { onFiles?(urls, position(sender)) }
        return !urls.isEmpty
    }
}
