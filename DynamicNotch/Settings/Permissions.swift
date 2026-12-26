import AppKit
import ApplicationServices

enum SystemSettingsPane: String {
    case calendars = "Privacy_Calendars", reminders = "Privacy_Reminders", accessibility = "Privacy_Accessibility", bluetooth = "Privacy_Bluetooth", files = "Privacy_FilesAndFolders"
    var url: URL { URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)")! }
}

enum Accessibility {
    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt once, then leads to the right Settings pane.
    static func request() {
        // Value of kAXTrustedCheckOptionPrompt, which Swift 6 rejects as shared mutable state.
        if !AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) {
            NSWorkspace.shared.open(SystemSettingsPane.accessibility.url)
        }
    }
}
