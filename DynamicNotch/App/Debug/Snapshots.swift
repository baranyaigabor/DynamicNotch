#if DEBUG
import SwiftUI

/// `DynamicNotch -snapshots <folder>` renders every state to PNG files without
/// touching the screen. Used for the README and for checking layouts.
@MainActor
enum Snapshots {
    static func render(to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let services = AppServices.preview()
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let modes: [(String, NotchGeometry)] = [
            ("notch", NotchGeometry(mode: .notch, screenFrame: screen, restingSize: CGSize(width: 190, height: 32))),
            ("island", NotchGeometry(mode: .island, screenFrame: screen, restingSize: CGSize(width: 120, height: 28))),
        ]
        let media = Activity(kind: .media, title: "Midnight City")
        for (name, geometry) in modes {
            shot("\(name)-idle", geometry, services, folder) { _ in }
            shot("\(name)-media", geometry, services, folder) { $0.setActivities([media]) }
            shot("\(name)-split", geometry, services, folder) {
                $0.setActivities([media, Activity(kind: .timer, title: "Timer", startedAt: .now, endsAt: .now + 754)])
            }
            shot("\(name)-meeting", geometry, services, folder) {
                $0.setActivities([Activity(kind: .meeting, title: "Standup", endsAt: .now + 272, url: URL(string: "https://meet.google.com/x"))])
            }
            shot("\(name)-volume", geometry, services, folder) { $0.present(.volume(level: 0.6, muted: false)) }
            shot("\(name)-battery", geometry, services, folder) { $0.present(.battery(percent: 82, charging: true, pluggedIn: true)) }
            shot("\(name)-airpods", geometry, services, folder) { $0.present(.bluetooth(name: "AirPods Pro", symbol: "airpods", battery: 90, connected: true)) }
            shot("\(name)-home", geometry, services, folder) { $0.expand(.home) }
            shot("\(name)-shelf", geometry, services, folder) { $0.expand(.shelf) }
            shot("\(name)-siri", geometry, services, folder) { $0.dock(width: 520, aura: true) }
        }
    }

    private static func shot(_ name: String, _ geometry: NotchGeometry, _ services: AppServices, _ folder: URL,
                             _ configure: (NotchStateMachine) -> Void) {
        let machine = NotchStateMachine(geometry: geometry)
        configure(machine)
        let size = CGSize(width: 760, height: 250)
        let backdrop = LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.36), Color(red: 0.02, green: 0.30, blue: 0.42)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
        let host = NSHostingView(rootView: NotchRootView(machine: machine).environment(services).background(backdrop))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -5000, y: -5000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: .now + 1)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appending(path: name + ".png"))
        window.orderOut(nil)
    }
}

extension AppServices {
    /// Invented sample data in a throwaway defaults suite.
    static func preview() -> AppServices {
        let defaults = UserDefaults(suiteName: "com.dynamicnotch.preview") ?? .standard
        defaults.removePersistentDomain(forName: "com.dynamicnotch.preview")
        let services = AppServices(settings: AppSettings(defaults: defaults), shelf: ShelfStore(defaults: defaults))
        services.media.loadPreview(NowPlaying(title: "Neon Skyline", artist: "The Sample Band", album: "Demo", bundleID: "com.apple.Music", isPlaying: false,
                                              duration: 243, elapsed: 97, isLiked: true), artwork: artwork())
        let day = Calendar.current.startOfDay(for: .now)
        func event(_ title: String, _ hour: Double, _ length: Double, _ color: NSColor, link: String? = nil, allDay: Bool = false) -> CalendarEvent {
            let start = day.addingTimeInterval(hour * 3600)
            return CalendarEvent(id: title, title: title, start: start, end: start.addingTimeInterval(length * 3600), isAllDay: allDay,
                                 color: color.cgColor, meetingURL: link.flatMap(URL.init))
        }
        services.calendar.loadPreview([
            event("Release day", 0, 24, .systemPurple, allDay: true),
            event("Design review", 23.5, 0.49, .systemBlue, link: "https://meet.google.com/abc"),
            event("Dinner", 19, 2, .systemOrange),
        ])
        return services
    }

    private static func artwork() -> CGImage? {
        let renderer = ImageRenderer(content: LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { Image(systemName: "waveform").font(.system(size: 54, weight: .bold)).foregroundStyle(.white) }
            .frame(width: 120, height: 120))
        renderer.scale = 2
        return renderer.cgImage
    }
}
#endif
