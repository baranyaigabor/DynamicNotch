import AppKit

/// Windows opened from the notch belong on the display that was clicked. The notch never becomes the
/// active window, so macOS would put them on the display of whatever app is active.
@MainActor
enum PopupScreen {
    /// The display with the pointer. Ask right at the click: later the pointer may be elsewhere.
    static var clicked: NSScreen? { NSScreen.containing(NSEvent.mouseLocation) ?? NSScreen.main }

    /// Leaves a window alone that is already there, the user may have moved it.
    static func move(_ window: NSWindow, to screen: NSScreen?) {
        guard let screen, let origin = origin(for: window.frame, on: screen.frame, visible: screen.visibleFrame) else { return }
        window.setFrameOrigin(origin)
    }

    /// Centred, but never with the title bar out of reach. Nil when the window is on that display already.
    nonisolated static func origin(for window: CGRect, on screen: CGRect, visible: CGRect) -> CGPoint? {
        guard !screen.contains(CGPoint(x: window.midX, y: window.midY)) else { return nil }
        return CGPoint(x: (visible.midX - window.width / 2).rounded(),
                       y: min(visible.midY - window.height / 2, visible.maxY - window.height).rounded())
    }

    /// Not `runModal`: it only returns once the dialog is closed, and the dialog picks its place while it opens.
    static func open(_ panel: NSOpenPanel, on screen: NSScreen?, then: @escaping @MainActor ([URL]) -> Void) {
        NSApp.activate()
        panel.begin { response in MainActor.assumeIsolated { then(response == .OK ? panel.urls : []) } }
        move(panel, to: screen)
    }
}
