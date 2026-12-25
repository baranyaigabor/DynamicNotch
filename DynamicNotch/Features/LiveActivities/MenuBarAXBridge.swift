import AppKit
import ApplicationServices

/// Opt-in: mirrors Live Activities from the menu bar through Accessibility.
/// Off by default, because macOS shows an indicator while another app reads the menu bar.
@MainActor
final class MenuBarAXBridge {
    var onChange: ((Activity?) -> Void)?
    private var observer: AccessibilityObserver?
    private var item: AXUIElement?
    private static let owner = "com.apple.controlcenter"

    func start() {
        guard observer == nil, AXIsProcessTrusted(),
              let pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.owner).first?.processIdentifier,
              let observer = AccessibilityObserver(pid: pid, handler: { [weak self] _ in self?.reload() }) else { return }
        self.observer = observer
        observer.observe([kAXCreatedNotification, kAXUIElementDestroyedNotification, kAXTitleChangedNotification, kAXValueChangedNotification])
        reload()
    }

    func stop() {
        observer = nil
        item = nil
        onChange?(nil)
    }

    func press() { if let item { AXUIElementPerformAction(item, kAXPressAction as CFString) } }

    /// Apple does not document the identifier, so match on its stable part.
    nonisolated static func isLiveActivity(identifier: String?) -> Bool {
        identifier?.lowercased().replacingOccurrences(of: "-", with: "").contains("liveactivit") ?? false
    }

    private func reload() {
        guard let bar = observer?.application.element("AXExtrasMenuBar") else { return }
        item = bar.elements(kAXChildrenAttribute).first { Self.isLiveActivity(identifier: $0.string(kAXIdentifierAttribute)) }
        guard let item else { onChange?(nil); return }
        observer?.observe([kAXTitleChangedNotification, kAXValueChangedNotification, kAXUIElementDestroyedNotification], on: item)
        let title = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].lazy.compactMap { item.string($0) }.first { !$0.isEmpty }
        onChange?(Activity(kind: .bridged, title: title ?? "Live Activity"))
    }
}
