import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let services = AppServices()

    /// Plain AppKit entry point: the notch is the whole interface, there is no menu bar item.
    static func main() {
        let app = NSApplication.shared, delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        services.reveal()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Unit tests are hosted in the app and must not open panels.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        #if DEBUG
        if let directory = UserDefaults.standard.string(forKey: "snapshots") {
            Snapshots.render(to: URL(fileURLWithPath: directory))
            return NSApp.terminate(nil)
        }
        #endif
        services.start()
        #if DEBUG
        if let state = UserDefaults.standard.string(forKey: "hold") { services.hold(state) }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) { services.stop() }
}
