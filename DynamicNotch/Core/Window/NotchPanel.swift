import AppKit
import SwiftUI

final class NotchPanel: NSPanel {
    /// Returns true when the gesture was consumed.
    var onScroll: ((NSEvent) -> Bool)?
    /// The text field lost the keyboard, to another window or by Escape.
    var onEditingEnd: (() -> Void)?
    /// A text field has the keyboard.
    var isEditing: Bool { isKeyWindow && firstResponder is NSText }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// AppKit would otherwise push the panel below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override func resignKey() { super.resignKey(); onEditingEnd?() }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let wasEditing = isEditing
        let changed = super.makeFirstResponder(responder)
        if wasEditing, !isEditing { onEditingEnd?() }
        return changed
    }

    /// Gives the keyboard back to the app the user was in. AppKit offers no direct way for the key window.
    func releaseKeyboard() {
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, onScroll?(event) == true { return }
        super.sendEvent(event)
    }
}

/// Lets the first click through, the panel is never the active window.
final class NotchHostingView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
        safeAreaRegions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Window content. The hosting view inside keeps one fixed size and stays pinned to
/// the top centre, so resizing the window never triggers a SwiftUI layout pass.
/// Hover is reported for the visible surface only, not for the transparent canvas.
final class NotchContainerView: NSView {
    var onHover: ((Bool) -> Void)?
    var hoverRect: CGRect = .zero {
        didSet { if hoverRect != oldValue { updateTrackingAreas() } }
    }
    private let hosting: NotchHostingView
    private var hoverArea: NSTrackingArea?
    private(set) var isInside = false

    init(hosting: NotchHostingView, canvas: CGSize) {
        self.hosting = hosting
        super.init(frame: .zero)
        autoresizesSubviews = false
        hosting.setFrameSize(canvas)
        addSubview(hosting)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }

    func setCanvas(_ size: CGSize) { hosting.setFrameSize(size); pin() }

    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); pin() }

    private func pin() { hosting.setFrameOrigin(CGPoint(x: (bounds.width - hosting.frame.width) / 2, y: 0)) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: hoverRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        hoverArea = area
        syncHover()
    }

    /// Always asks for the real pointer position: resizing sends no enter/exit event,
    /// and an event may still belong to the previous, larger area.
    func syncHover() {
        guard let window else { return }
        report(hoverRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    override func mouseEntered(with event: NSEvent) { syncHover() }
    override func mouseExited(with event: NSEvent) { syncHover() }

    private func report(_ inside: Bool) {
        guard inside != isInside else { return }
        isInside = inside
        onHover?(inside)
    }
}
