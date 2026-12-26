import Foundation

enum Theme: String, CaseIterable, Identifiable {
    case liquidGlass, pureBlack
    var id: Self { self }
    var title: String { self == .liquidGlass ? "Liquid Glass" : "Pure Black" }
}

enum DisplayMode: String, CaseIterable, Identifiable {
    case all, main, notched
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "All displays"
        case .main: "Main display"
        case .notched: "Built-in notch only"
        }
    }
}

enum ExternalStyle: String, CaseIterable, Identifiable {
    case island, notch
    var id: Self { self }
    var title: String { self == .island ? "Floating island" : "Notch" }
}

/// Which file of the shelf is on the left.
enum ShelfOrder: String, CaseIterable, Identifiable {
    case oldestFirst, newestFirst
    var id: Self { self }
    var title: String { self == .oldestFirst ? "Added first" : "Added last" }
}

/// UserDefaults-backed preferences. `onChange` lets the app start or stop modules.
@MainActor @Observable
final class AppSettings {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    var theme: Theme { didSet { save(theme.rawValue, "theme") } }
    var displayMode: DisplayMode { didSet { save(displayMode.rawValue, "displayMode") } }
    var externalStyle: ExternalStyle { didSet { save(externalStyle.rawValue, "externalStyle") } }
    var opensOnHover: Bool { didSet { save(opensOnHover, "opensOnHover") } }
    var hoverDelay: Double { didSet { save(hoverDelay, "hoverDelay") } }
    var haptics: Bool { didSet { save(haptics, "haptics") } }
    var hidesInFullscreen: Bool { didSet { save(hidesInFullscreen, "hidesInFullscreen") } }

    /// Last length chosen on the timer wheels, in seconds.
    var customTimer: Int { didSet { save(customTimer, "customTimer") } }

    var media: Bool { didSet { save(media, "media") } }
    /// Sends the track title, artist, album and length to LRCLIB, and loads the singers of known songs from GitHub. Off by default because it uses the network.
    var onlineLyrics: Bool { didSet { save(onlineLyrics, "onlineLyrics") } }
    /// The button in the player. Only matters while a song has lyrics.
    var showsLyrics: Bool { didSet { save(showsLyrics, "showsLyrics") } }
    var calendar: Bool { didSet { save(calendar, "calendar") } }
    var meetingCountdown: Bool { didSet { save(meetingCountdown, "meetingCountdown") } }
    var agents: Bool { didSet { save(agents, "agents") } }
    var reminders: Bool { didSet { save(reminders, "reminders") } }
    var microphoneMute: Bool { didSet { save(microphoneMute, "microphoneMute") } }
    var opensOnDrag: Bool { didSet { save(opensOnDrag, "opensOnDrag") } }
    var shelfOrder: ShelfOrder { didSet { save(shelfOrder.rawValue, "shelfOrder") } }
    var privacyIndicators: Bool { didSet { save(privacyIndicators, "privacyIndicators") } }
    var screenIndicator: Bool { didSet { save(screenIndicator, "screenIndicator") } }
    var downloads: Bool { didSet { save(downloads, "downloads") } }
    var volumeHUD: Bool { didSet { save(volumeHUD, "volumeHUD") } }
    var brightnessHUD: Bool { didSet { save(brightnessHUD, "brightnessHUD") } }
    var batteryHUD: Bool { didSet { save(batteryHUD, "batteryHUD") } }
    var bluetoothHUD: Bool { didSet { save(bluetoothHUD, "bluetoothHUD") } }
    var siriDocking: Bool { didSet { save(siriDocking, "siriDocking") } }
    var siriAura: Bool { didSet { save(siriAura, "siriAura") } }
    var menuBarBridge: Bool { didSet { save(menuBarBridge, "menuBarBridge") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // `bool(forKey:)` also understands the strings that launch arguments and `defaults write` produce.
        func flag(_ key: String, _ fallback: Bool = true) -> Bool { defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key) }
        func choice<T: RawRepresentable>(_ key: String, _ fallback: T) -> T where T.RawValue == String {
            defaults.string(forKey: key).flatMap { T(rawValue: $0) } ?? fallback
        }
        theme = choice("theme", .liquidGlass)
        displayMode = choice("displayMode", .all)
        externalStyle = choice("externalStyle", .island)
        opensOnHover = flag("opensOnHover")
        hoverDelay = defaults.object(forKey: "hoverDelay") == nil ? 0.18 : defaults.double(forKey: "hoverDelay")
        haptics = flag("haptics")
        hidesInFullscreen = flag("hidesInFullscreen")
        customTimer = defaults.object(forKey: "customTimer") == nil ? 120 : defaults.integer(forKey: "customTimer")
        media = flag("media")
        onlineLyrics = flag("onlineLyrics", false)
        showsLyrics = flag("showsLyrics")
        calendar = flag("calendar")
        meetingCountdown = flag("meetingCountdown")
        agents = flag("agents")
        reminders = flag("reminders")
        microphoneMute = flag("microphoneMute")
        opensOnDrag = flag("opensOnDrag")
        shelfOrder = choice("shelfOrder", .oldestFirst)
        privacyIndicators = flag("privacyIndicators")
        screenIndicator = flag("screenIndicator")
        downloads = flag("downloads")
        volumeHUD = flag("volumeHUD")
        brightnessHUD = flag("brightnessHUD")
        batteryHUD = flag("batteryHUD")
        bluetoothHUD = flag("bluetoothHUD")
        siriDocking = flag("siriDocking")
        siriAura = flag("siriAura")
        menuBarBridge = flag("menuBarBridge", false)
    }

    var tabs: [NotchTab] {
        NotchTab.allCases.filter { tab in
            switch tab {
            case .home, .shelf: true
            case .calendar: calendar
            case .agents: agents
            case .reminders: reminders
            }
        }
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        onChange?()
    }
}
