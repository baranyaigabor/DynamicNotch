import AppKit

@MainActor
enum AirDropService {
    private static var sheet: AirDropSheet?

    /// Opens the native AirDrop sheet. Returns false when AirDrop cannot take the items.
    @discardableResult
    static func send(_ urls: [URL], on screen: NSScreen? = PopupScreen.clicked) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return false
        }
        NSApp.activate()
        sheet?.close()
        sheet = screen.map { screen in AirDropSheet(on: screen) { if sheet === $0 { sheet = nil } } }
        service.delegate = sheet
        service.perform(withItems: urls)
        return true
    }

    static func chooseFiles() {
        let panel = NSOpenPanel(), screen = PopupScreen.clicked
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "AirDrop"
        PopupScreen.open(panel, on: screen) { if !$0.isEmpty { send($0, on: screen) } }
    }
}

/// AirDrop opens in the middle of the window it is sent from. The notch sits at the top edge,
/// so an invisible window in the middle of its display stands in for it.
@MainActor
private final class AirDropSheet: NSObject, @preconcurrency NSSharingServiceDelegate {
    private let source: NSWindow
    private let onEnd: (AirDropSheet) -> Void

    init(on screen: NSScreen, onEnd: @escaping (AirDropSheet) -> Void) {
        source = NSPanel(contentRect: CGRect(x: screen.visibleFrame.midX - 1, y: screen.visibleFrame.midY - 1, width: 2, height: 2),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.onEnd = onEnd
        super.init()
        source.isReleasedWhenClosed = false
        source.isOpaque = false
        source.backgroundColor = .clear
        source.ignoresMouseEvents = true
        source.hidesOnDeactivate = false
        source.level = .floating
        source.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        source.orderFrontRegardless()
    }

    func close() { source.close(); onEnd(self) }

    func sharingService(_ service: NSSharingService, sourceWindowForShareItems items: [Any],
                        sharingContentScope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? { source }
    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { close() }
    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) { close() }
}
