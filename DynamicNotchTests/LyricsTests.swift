import Foundation
import SwiftUI
import Testing
@testable import DynamicNotch

/// Stands in for LRCLIB. Routes by path and track_name, can fail or stall on demand.
private actor FakeLRCLIB {
    private(set) var requests: [URLRequest] = []
    var failures = 0
    var routes: [String: (Int, Data)] = [:]
    var stalled: Set<String> = []

    func handle(_ request: URLRequest) async throws -> (status: Int, body: Data) {
        requests.append(request)
        if failures > 0 {
            failures -= 1
            throw URLError(.timedOut)
        }
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let track = items.first { $0.name == "track_name" }?.value ?? ""
        if stalled.contains(track) { try await Task.sleep(for: .milliseconds(300)) }
        let (status, body) = routes["\(request.url!.path) \(track)"] ?? (404, Data())
        return (status, body)
    }

    func route(_ path: String, _ track: String, _ status: Int, _ body: String) {
        routes["\(path) \(track)"] = (status, Data(body.utf8))
    }

    func setFailures(_ count: Int) { failures = count }
    func setStalled(_ track: String) { stalled.insert(track) }
}

private let queenRecord = #"{"trackName":"Bohemian Rhapsody","artistName":"Queen","duration":355,"instrumental":false,"plainLyrics":"Is this the real life?","syncedLyrics":"[00:01.00]Is this the real life?\n[00:05.50]Is this just fantasy?"}"#

private func song(_ title: String = "Bohemian Rhapsody", artist: String = "Queen", bundle: String? = "com.apple.Music") -> NowPlaying {
    NowPlaying(title: title, artist: artist, album: "A Night at the Opera", bundleID: bundle, isPlaying: true, duration: 355, elapsed: 0, timestamp: .now)
}

/// Waits until the in-flight lookup finishes. Bounded, so a broken test fails instead of hanging.
@MainActor
private func settle(_ service: LyricsService) async {
    var ticks = 0
    while service.state == .loading, ticks < 400 {
        ticks += 1
        try? await Task.sleep(for: .milliseconds(5))
    }
}

struct LyricParserTests {
    @Test func readsSeveralStampsPerLineAndSorts() {
        let lines = LyricsService.parseLRC("""
        [ti:Song]
        [ar:Artist]
        [offset:0]
        [00:10.00]Line one
        [00:05.50][00:20.25]Line two
        [01:02]Line three
        """)
        #expect(lines.map(\.time) == [5.5, 10, 20.25, 62])
        #expect(lines.map(\.text) == ["Line two", "Line one", "Line two", "Line three"])
    }

    @Test func acceptsCRLFAndMillisecondFractions() {
        let lines = LyricsService.parseLRC("[00:01.250]A\r\n[00:02.5]B\r\n")
        #expect(lines.map(\.time) == [1.25, 2.5])
        #expect(lines.map(\.text) == ["A", "B"])
    }

    @Test func ignoresPlainTextAndMalformedStamps() {
        #expect(LyricsService.parseLRC("Just words\nno stamps at all").isEmpty)
        #expect(LyricsService.parseLRC("[xx:yy]Nope\n[00:99.00]Too long is not a stamp").isEmpty)
    }

    @Test func keepsBlankLinesAsGaps() {
        let lines = LyricsService.parseLRC("[00:01.00]Hello\n[00:04.00]\n")
        #expect(lines.count == 2 && lines[1].text.isEmpty && lines[1].time == 4)
    }

    @Test func lineIndexFindsTheCurrentLine() {
        let lines = [5.0, 10.0, 20.0].map { LyricsService.LyricLine(time: $0, text: "\($0)") }
        #expect(LyricsService.lineIndex(in: lines, at: 4.9) == nil)
        #expect(LyricsService.lineIndex(in: lines, at: 5) == 0)
        #expect(LyricsService.lineIndex(in: lines, at: 12) == 1)
        #expect(LyricsService.lineIndex(in: lines, at: 20) == 2)
        #expect(LyricsService.lineIndex(in: lines, at: 99) == 2)
        #expect(LyricsService.lineIndex(in: [], at: 1) == nil)
    }

    @Test func requestCarriesEscapedTrackParameters() throws {
        let url = try #require(LyricsService.getURL(.init(title: "Stay + Go & More", artist: "Queen", album: "", duration: 355.4)))
        #expect(url.host() == "lrclib.net" && url.path() == "/api/get")
        #expect(url.absoluteString.contains("Stay%20%2B%20Go%20%26%20More"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.first { $0.name == "track_name" }?.value == "Stay + Go & More")
        #expect(items.first { $0.name == "duration" }?.value == "355")
        #expect(!items.contains { $0.name == "album_name" })
    }
}

@MainActor
struct LyricsServiceTests {
    @Test func sameTrackIsLookedUpOnce() async {
        let fake = FakeLRCLIB()
        await fake.route("/api/get", "Bohemian Rhapsody", 200, queenRecord)
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song())
        service.update(isEnabled: true, nowPlaying: song())
        service.update(isEnabled: true, nowPlaying: song())
        await settle(service)
        let count = await fake.requests.count
        #expect(count == 2)
        #expect(service.state == .synced([.init(time: 1, text: "Is this the real life?"), .init(time: 5.5, text: "Is this just fantasy?")]))
    }

    @Test func requestsCarryGenericUserAgentAndNoCookies() async {
        let fake = FakeLRCLIB()
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song())
        await settle(service)
        let request = await fake.requests.first
        #expect(request?.value(forHTTPHeaderField: "User-Agent") == "DynamicNotch")
        #expect(request?.httpShouldHandleCookies == false)
    }

    @Test func nonMusicAppsMakeNoRequest() async {
        let fake = FakeLRCLIB()
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song("Some video title", artist: "Channel", bundle: "com.google.Chrome"))
        #expect(service.state == .unavailable)
        service.update(isEnabled: true, nowPlaying: song("Unknown", artist: "", bundle: nil))
        #expect(service.state == .unavailable)
        await settle(service)
        let count = await fake.requests.count
        #expect(count == 0)
    }

    @Test func disabledMakesNoRequestAndShowsNothing() async {
        let fake = FakeLRCLIB()
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: false, nowPlaying: song())
        #expect(service.state == .off)
        let count = await fake.requests.count
        #expect(count == 0)
    }

    @Test func fallsBackToSearchWhenExactMatchIsMissing() async {
        let fake = FakeLRCLIB()
        let results = #"[{"trackName":"Bohemian Rhapsody (Remastered)","artistName":"Queen","duration":355,"syncedLyrics":"[00:02.00]Found it"},{"trackName":"Bohemian Rhapsody","artistName":"Someone Else","duration":200,"plainLyrics":"Wrong"},{"trackName":"Bohemian Rhapsody","artistName":"Queen","duration":356,"syncedLyrics":"[00:03.00]Best"}]"#
        await fake.route("/api/search", "Bohemian Rhapsody", 200, results)
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song())
        await settle(service)
        let count = await fake.requests.count
        #expect(count == 2)
        #expect(service.state == .synced([.init(time: 3, text: "Best")]))
    }

    @Test func plainLyricsOnlyGiveAPlainState() async {
        let fake = FakeLRCLIB()
        await fake.route("/api/get", "Bohemian Rhapsody", 200, #"{"trackName":"Bohemian Rhapsody","artistName":"Queen","plainLyrics":"Words only","syncedLyrics":null}"#)
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song())
        await settle(service)
        #expect(service.state == .plain("Words only"))
    }

    @Test func missesAreCachedButFailuresAreNot() async {
        let fake = FakeLRCLIB()
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song("Nothing Here", artist: "Nobody"))
        await settle(service)
        #expect(service.state == .unavailable)
        service.update(isEnabled: true, nowPlaying: song("Other", artist: "Nobody"))
        await settle(service)
        let before = await fake.requests.count
        service.update(isEnabled: true, nowPlaying: song("Nothing Here", artist: "Nobody"))
        await settle(service)
        let after = await fake.requests.count
        #expect(after == before)

        await fake.route("/api/get", "Flaky", 200, queenRecord)
        await fake.setFailures(1)
        service.update(isEnabled: true, nowPlaying: song("Flaky", artist: "Queen"))
        await settle(service)
        #expect(service.state == .unavailable)
        service.update(isEnabled: true, nowPlaying: song("Other", artist: "Nobody"))
        service.update(isEnabled: true, nowPlaying: song("Flaky", artist: "Queen"))
        await settle(service)
        #expect(service.state == .synced([.init(time: 1, text: "Is this the real life?"), .init(time: 5.5, text: "Is this just fantasy?")]))
    }

    @Test func staleAnswersAreIgnored() async {
        let fake = FakeLRCLIB()
        await fake.route("/api/get", "Slow", 200, queenRecord)
        await fake.route("/api/get", "Fast", 200, #"{"trackName":"Fast","artistName":"Queen","syncedLyrics":"[00:01.00]Fast line"}"#)
        await fake.setStalled("Slow")
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song("Slow", artist: "Queen"))
        service.update(isEnabled: true, nowPlaying: song("Fast", artist: "Queen"))
        await settle(service)
        try? await Task.sleep(for: .milliseconds(400))
        #expect(service.state == .synced([.init(time: 1, text: "Fast line")]))
    }
}

@MainActor
struct LyricMatchTests {
    @Test func splitsJoinedArtists() {
        #expect(LyricsService.artists("¥$, Kanye West & Ty Dolla $ign") == ["¥$", "kanye west", "ty dolla $ign"])
        #expect(LyricsService.artists("Adele feat. X Ambassadors") == ["adele", "x ambassadors"])
    }

    @Test func rejectsTheSameTitleByAnotherArtist() async {
        let fake = FakeLRCLIB()
        await fake.route("/api/search", "Bohemian Rhapsody", 200, "[\(queenRecord)]")
        let service = LyricsService(fetch: { try await fake.handle($0) })
        service.update(isEnabled: true, nowPlaying: song(artist: "Someone Else"))
        await settle(service)
        #expect(service.state == .unavailable)
        service.update(isEnabled: true, nowPlaying: song(artist: "Queen & David Bowie"))
        await settle(service)
        #expect(service.state != .unavailable)
    }
}

struct LyricsClockTests {
    @Test func aLineBeginsWhereTheSongWillBe() {
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        var item = NowPlaying(isPlaying: true, duration: 200, elapsed: 30, timestamp: start)
        #expect(LyricsClock<EmptyView>.date(of: 42, in: item) == start + 12)
        item.rate = 2
        #expect(LyricsClock<EmptyView>.date(of: 42, in: item) == start + 6)
        // The position drawn at that date is the line's own.
        #expect(item.elapsed(at: LyricsClock<EmptyView>.date(of: 42, in: item)) == 42)
    }
}

struct LyricsTimingTests {
    private typealias Line = LyricsService.LyricLine
    private func version(_ times: [Double], _ texts: [String] = ["One", "Two!", "Three", "Four"]) -> [LyricsService.LyricLine] {
        zip(times, texts).map { .init(time: $0, text: $1) }
    }
    private func times(_ lines: [LyricsService.LyricLine]) -> [Double] { lines.map { ($0.time * 100).rounded() / 100 } }

    @Test func takesTheMiddleOfIndependentVersions() {
        let agreed = LyricsService.agree(version([0.5, 6.5, 12.6, 20]), with: [version([0.1, 6.2, 12.2, 19.6]), version([0.3, 6.3, 12.5, 19.7])])
        #expect(times(agreed) == [0.3, 6.3, 12.5, 19.7])
        #expect(agreed.map(\.text) == ["One", "Two!", "Three", "Four"])
    }

    @Test func copiesHaveOneVoice() {
        let copy = version([0.1, 6.1, 12.1, 19.1])
        // Three copies and the original version: two opinions, so the middle between them.
        #expect(times(LyricsService.agree(version([0.5, 6.5, 12.5, 19.5]), with: [copy, copy, copy])) == [0.3, 6.3, 12.3, 19.3])
    }

    @Test func aLineOnlyOneVersionHasMovesWithItsNeighbour() {
        let other = version([0.1, 6.1, 12.1], ["one", "two", "something else"])
        #expect(times(LyricsService.agree(version([0.5, 6.5, 12.5, 19.5]), with: [other])) == [0.3, 6.3, 12.3, 19.3])
    }

    @Test func otherSongsAndNoVersionsChangeNothing() {
        let own = version([0.5, 6.5, 12.5, 19.5])
        #expect(LyricsService.agree(own, with: []) == own)
        #expect(LyricsService.agree(own, with: [version([0.5, 6.5, 12.5, 19.5], ["a", "b", "c", "d"])]) == own)
        // The same words far away belong to another verse or recording.
        #expect(LyricsService.agree(own, with: [version([30, 36, 42, 49])]) == own)
    }

    @Test func breathsAreNoInstrumentalBreaks() {
        let lines = version([0, 3, 4, 10, 16], ["One", "", "Two", "", "Three"])
        #expect(LyricsService.tidy(lines).map(\.text) == ["One", "Two", "", "Three"])
    }
}
