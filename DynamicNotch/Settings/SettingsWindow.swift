import AppKit
import SwiftUI

/// The standard macOS settings window: icon tabs in the toolbar, one pane at a time.
/// Created on demand and released on close, so it costs nothing while hidden.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    private static let size = CGSize(width: 560, height: 440)
    private let window: NSWindow
    private let onClose: () -> Void

    init(services: AppServices, onClose: @escaping () -> Void) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in SettingsPane.allCases {
            let host = NSHostingController(rootView: pane.content.environment(services))
            host.sizingOptions = []
            host.preferredContentSize = Self.size
            host.title = pane.title
            let item = NSTabViewItem(viewController: host)
            item.label = pane.title
            item.image = AppSymbol.image(pane.symbol)
            tabs.addTabViewItem(item)
        }
        window = NSWindow(contentViewController: tabs)
        self.onClose = onClose
        super.init()
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.setContentSize(Self.size)
        window.center()
    }

    func show(on screen: NSScreen?) {
        PopupScreen.move(window, to: screen)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    #if DEBUG
    var snapshotWindow: NSWindow { window }
    #endif

    func windowWillClose(_ notification: Notification) {
        // Let AppKit finish closing before the controller goes away.
        DispatchQueue.main.async { [self] in window.contentViewController = nil; onClose() }
    }
}
