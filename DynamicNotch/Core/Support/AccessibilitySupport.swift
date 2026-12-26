import AppKit
import ApplicationServices

extension AXUIElement {
    func value(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success ? value : nil
    }

    func string(_ attribute: String) -> String? { value(attribute) as? String }

    func element(_ attribute: String) -> AXUIElement? {
        guard let value = value(attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    func elements(_ attribute: String) -> [AXUIElement] { value(attribute) as? [AXUIElement] ?? [] }

    var size: CGSize? {
        guard let value = value(kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) ? size : nil
    }

    /// Position and size from one answer. Read one after the other they can belong to different moments.
    var frame: CGRect? {
        guard let value = value("AXFrame"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &frame) ? frame : nil
    }

    var position: CGPoint? {
        guard let value = value(kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) ? point : nil
    }

    @discardableResult
    func move(to point: CGPoint) -> Bool {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        return AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, value) == .success
    }
}

/// AXObserver tied to one process and the main run loop.
@MainActor
final class AccessibilityObserver {
    let application: AXUIElement
    private let observer: AXObserver
    private let handler: @MainActor (String) -> Void

    init?(pid: pid_t, handler: @escaping @MainActor (String) -> Void) {
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, notification, context in
            guard let context else { return }
            let owner = Unmanaged<AccessibilityObserver>.fromOpaque(context).takeUnretainedValue()
            let name = notification as String
            MainActor.assumeIsolated { owner.handler(name) }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return nil }
        observer = created
        application = AXUIElementCreateApplication(pid)
        self.handler = handler
        // A hung target must never block the notch.
        AXUIElementSetMessagingTimeout(application, 0.25)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    isolated deinit { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }

    func observe(_ notifications: [String], on element: AXUIElement? = nil) {
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in notifications { AXObserverAddNotification(observer, element ?? application, name as CFString, context) }
    }
}
