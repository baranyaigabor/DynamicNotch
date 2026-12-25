import AppKit

/// Low Power Mode, screen lock and sleep.
@MainActor @Observable
final class PowerStateMonitor {
    private(set) var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// True while the screen is locked or the Mac sleeps: pause everything optional.
    private(set) var isSuspended = false
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var locked = false { didSet { update() } }
    @ObservationIgnored private var asleep = false { didSet { update() } }

    func start() {
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.locked = true }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.locked = false }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            observe(workspace, name) { $0.asleep = true }
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            observe(workspace, name) { $0.asleep = false }
        }
        observe(.default, .NSProcessInfoPowerStateDidChange) {
            $0.isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ action: @escaping @MainActor @Sendable (PowerStateMonitor) -> Void) {
        // Lives as long as the app, so the token is not kept.
        _ = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    private func update() {
        let suspended = locked || asleep
        guard suspended != isSuspended else { return }
        isSuspended = suspended
        onChange?()
    }
}
