import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let services = AppServices()
    private var signals: [DispatchSourceSignal] = []

    /// Plain AppKit entry point: the notch is the whole interface, there is no menu bar item.
    static func main() {
        let app = NSApplication.shared, delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// Never visible for an accessory app, but it makes the standard shortcuts work in Settings.
    private func makeMenu() -> NSMenu {
        let menu = NSMenu(), item = NSMenuItem(), commands = NSMenu()
        commands.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        commands.addItem(withTitle: "Quit DynamicNotch", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.submenu = commands
        menu.addItem(item)
        return menu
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
        NSApp.mainMenu = makeMenu()
        quitCleanlyOnSignals()
        services.start()
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "events") { EventProbe.start() }
        if let state = UserDefaults.standard.string(forKey: "hold") { services.hold(state) }
        #endif
    }

    /// `killall` would otherwise leave microphones muted and agents running.
    private func quitCleanlyOnSignals() {
        signals = [SIGTERM, SIGINT].map { number in
            // Handled below. Ignoring it instead would be inherited by every tool the app starts.
            signal(number) { _ in }
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.activate()
            return source
        }
    }

    func applicationWillTerminate(_ notification: Notification) { services.stop() }
}
