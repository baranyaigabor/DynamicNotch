import SwiftUI

@main
struct DynamicNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            Button("Settings…") { delegate.services.showSettings() }.keyboardShortcut(",")
            Button("Setup Guide…") { delegate.services.showOnboarding() }
            Divider()
            Button("Quit DynamicNotch") { NSApp.terminate(nil) }.keyboardShortcut("q")
        } label: {
            Image(nsImage: Self.menuBarIcon).accessibilityLabel("DynamicNotch")
        }
    }

    /// The artwork fills the middle third of its square, so crop to it.
    private static let menuBarIcon: NSImage = {
        guard let url = Bundle.main.url(forResource: "logo-white", withExtension: "svg"), let logo = NSImage(contentsOf: url) else {
            return NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: nil) ?? NSImage()
        }
        logo.size = CGSize(width: 512, height: 512)
        let artwork = CGRect(x: 78, y: 180, width: 356, height: 146)
        let icon = NSImage(size: CGSize(width: 24, height: 24 * artwork.height / artwork.width), flipped: false) { rect in
            logo.draw(in: rect, from: artwork, operation: .sourceOver, fraction: 1)
            return true
        }
        icon.isTemplate = true
        return icon
    }()
}
