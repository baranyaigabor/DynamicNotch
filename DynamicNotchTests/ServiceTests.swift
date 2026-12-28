import AppKit
import Foundation
import Testing
@testable import DynamicNotch

struct AdapterStreamTests {
    private func line(_ json: String) -> Data { Data((json + "\n").utf8) }

    @Test func mergesDiffsIntoSnapshots() throws {
        let decoder = AdapterStreamDecoder()
        let first = decoder.feed(line(#"{"type":"data","diff":false,"payload":{"title":"A","artist":"B","playing":true,"durationMicros":200000000,"elapsedTimeMicros":5000000,"playbackRate":1,"supportedCommands":[{"id":4,"enabled":true},{"id":5,"enabled":false}]}}"#))
        let item = try #require(first.first?.nowPlaying)
        #expect(item.title == "A" && item.duration == 200 && item.elapsed == 5 && item.isPlaying)
        #expect(item.supports(.next) && !item.supports(.previous))
        let second = try #require(decoder.feed(line(#"{"type":"data","diff":true,"payload":{"playing":false,"artist":null}}"#)).first?.nowPlaying)
        #expect(second.title == "A" && second.artist.isEmpty && !second.isPlaying)
    }

    @Test func handlesSplitAndJoinedChunks() {
        let decoder = AdapterStreamDecoder()
        let data = line(#"{"type":"data","diff":false,"payload":{"title":"A","playing":true}}"#) + line(#"{"type":"data","diff":false,"payload":{}}"#)
        #expect(decoder.feed(data.prefix(20)).isEmpty)
        let rest = decoder.feed(data.dropFirst(20))
        #expect(rest.count == 2 && rest[0].nowPlaying != nil && rest[1].nowPlaying == nil)
    }

    @Test func ignoresGarbage() { #expect(AdapterStreamDecoder().feed(Data("not json\n".utf8)).isEmpty) }

    @Test func elapsedTimeFollowsTheClockOnlyWhilePlaying() {
        let start = Date(timeIntervalSince1970: 1000)
        var item = NowPlaying(title: "A", isPlaying: true, duration: 60, elapsed: 10, timestamp: start, rate: 1)
        #expect(item.elapsed(at: start + 5) == 15)
        #expect(item.elapsed(at: start + 500) == 60)
        item.isPlaying = false
        #expect(item.elapsed(at: start + 5) == 10)
    }
}

@MainActor
struct CalendarPagingTests {
    @Test func returnsToTodayAfterPaging() {
        let service = CalendarService()
        service.selectedDay = DayIndex.date(at: DayIndex.index(of: .now) + 21)
        #expect(service.selectedDay != service.today)
        service.returnToToday()
        #expect(service.selectedDay == Calendar.current.startOfDay(for: .now))
    }
}

struct CalendarTests {
    @Test func findsMeetingLinks() {
        #expect(MeetingLink.find(in: [nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=x now"])?.host() == "us02web.zoom.us")
        #expect(MeetingLink.find(in: ["https://meet.google.com/abc-defg-hij"]) != nil)
        #expect(MeetingLink.find(in: ["https://teams.microsoft.com/l/meetup-join/1"]) != nil)
    }

    @Test func rejectsLookalikeHosts() {
        #expect(MeetingLink.find(in: ["https://evilzoom.us/j/1", "https://zoom.us.example.com/j/1", "http://zoom.us/j/1"]) == nil)
    }

    @Test func dayIndexRoundTripsAcrossDaylightSaving() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Budapest")!
        let first = DayIndex.index(of: calendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!, calendar: calendar)
        for index in first..<(first + 730) {
            #expect(DayIndex.index(of: DayIndex.date(at: index, calendar: calendar), calendar: calendar) == index)
        }
        #expect(calendar.component(.year, from: DayIndex.date(at: first + 365, calendar: calendar)) == 2027)
    }
}

struct SettingsPaneTests {
    @Test(arguments: SettingsPane.allCases) func everyPaneHasASymbol(pane: SettingsPane) {
        #expect(AppSymbol.image(pane.symbol) != nil)
    }
}

struct MonitorTests {
    @Test func recognisesUnfinishedDownloads() {
        #expect(DownloadMonitor.partialFiles(in: ["a.zip", "b.zip.crdownload", "c.dmg.download", "d.part"]) == ["b.zip.crdownload", "c.dmg.download", "d.part"])
    }

    @Test func announcesPowerChangesOnce() {
        typealias Power = SystemHUDMonitor.PowerState
        let battery = Power(percent: 21, charging: false, pluggedIn: false)
        #expect(!SystemHUDMonitor.shouldAnnounce(nil, battery))
        #expect(SystemHUDMonitor.shouldAnnounce(battery, Power(percent: 21, charging: true, pluggedIn: true)))
        #expect(SystemHUDMonitor.shouldAnnounce(battery, Power(percent: 20, charging: false, pluggedIn: false)))
        #expect(!SystemHUDMonitor.shouldAnnounce(Power(percent: 20, charging: false, pluggedIn: false), Power(percent: 19, charging: false, pluggedIn: false)))
    }

    @Test func matchesLiveActivityIdentifiers() {
        #expect(MenuBarAXBridge.isLiveActivity(identifier: "com.apple.menuextra.live-activity.1"))
        #expect(!MenuBarAXBridge.isLiveActivity(identifier: "com.apple.menuextra.wifi") && !MenuBarAXBridge.isLiveActivity(identifier: nil))
    }
}

@MainActor
struct PersistenceTests {
    private func defaults(_ name: String = #function) -> UserDefaults {
        let suite = UserDefaults(suiteName: "tests.\(name)")!
        suite.removePersistentDomain(forName: "tests.\(name)")
        return suite
    }

    @Test func settingsSurviveARestart() {
        let store = defaults()
        let settings = AppSettings(defaults: store)
        #expect(!settings.menuBarBridge && settings.hoverDelay == 0.18)
        settings.theme = .pureBlack
        settings.hoverDelay = 0.3
        #expect(settings.shelfOrder == .oldestFirst)
        settings.shelfOrder = .newestFirst
        let reloaded = AppSettings(defaults: store)
        #expect(reloaded.theme == .pureBlack && reloaded.hoverDelay == 0.3 && reloaded.shelfOrder == .newestFirst)
    }

    @Test func settingsAcceptStringValues() {
        let store = defaults()
        store.set("NO", forKey: "media")
        store.set("YES", forKey: "menuBarBridge")
        store.set("0.4", forKey: "hoverDelay")
        let settings = AppSettings(defaults: store)
        #expect(!settings.media && settings.menuBarBridge && settings.hoverDelay == 0.4)
    }

    @Test func shelfKeepsReferencesAndDropsMissingFiles() throws {
        let store = defaults()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appending(path: "a.txt"), b = folder.appending(path: "b.txt")
        for url in [a, b] { try Data("x".utf8).write(to: url) }
        let shelf = ShelfStore(defaults: store)
        shelf.add([a, b, a])
        #expect(shelf.items.count == 2)
        try FileManager.default.removeItem(at: b)
        #expect(ShelfStore(defaults: store).items.map(\.name) == ["a.txt"])
        shelf.remove(shelf.items)
        #expect(shelf.items.isEmpty && ShelfStore(defaults: store).items.isEmpty)
    }
}
