import AppKit

@MainActor
enum AirDropService {
    /// Opens the native AirDrop sheet. Returns false when AirDrop cannot take the items.
    @discardableResult
    static func send(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else {
            NSSound.beep()
            return false
        }
        NSApp.activate()
        service.perform(withItems: urls)
        return true
    }

    static func chooseFiles() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "AirDrop"
        NSApp.activate()
        if panel.runModal() == .OK { send(panel.urls) }
    }
}
