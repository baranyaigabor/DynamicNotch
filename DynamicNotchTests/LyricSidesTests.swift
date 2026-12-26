import Foundation
import Testing
@testable import DynamicNotch

/// Invented songs throughout.
@Suite struct LyricSidesTests {
    private static let index = Data("""
    {"metadata":[["artists",["Ada","Ben"]],["musicName",["Two Rivers"]]],"rawLyricFile":"1-2-abc.ttml"}
    {"metadata":[["artists",["Someone Else"]],["musicName",["Two Rivers"]]],"rawLyricFile":"1-2-other.ttml"}
    {"metadata":[["artists",["Ada"]],["musicName",["Bad"]]],"rawLyricFile":"../../escape.ttml"}
    not json
    """.utf8)
    private static let song = Data("""
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>
    <p begin="00:10.500" end="00:12.000" ttm:agent="v1"><span begin="00:10.500">Down</span> <span>by the river</span><span ttm:role="x-bg"><span>(river)</span></span></p>
    <p begin="1:02.250" end="1:04" ttm:agent="v2"><span>I wait for you</span><span ttm:role="x-translation">Ich warte</span></p>
    <p begin="70.5" end="72" ttm:agent="v1000"><span>Together now</span></p>
    </div></body></tt>
    """.utf8)

    private actor Server {
        var asked: [String] = []
        func answer(_ request: URLRequest) -> (status: Int, body: Data) {
            let path = request.url?.lastPathComponent ?? ""
            asked.append(path)
            return switch path {
            case "raw-lyrics-index.jsonl": (200, LyricSidesTests.index)
            case "1-2-abc.ttml": (200, LyricSidesTests.song)
            default: (404, Data())
            }
        }
    }
    private func folder() -> URL { FileManager.default.temporaryDirectory.appending(path: UUID().uuidString) }

    @Test func readsSingersWithoutBackingVocals() {
        #expect(LyricSides.parse(Self.song) == [
            .init(time: 10.5, text: "Down by the river", isSecond: false),
            .init(time: 62.25, text: "I wait for you", isSecond: true),
            .init(time: 70.5, text: "Together now", isSecond: false),
        ])
        #expect(LyricSides.parse(Data("<tt><p>".utf8)).isEmpty)
    }

    @Test func indexTakesOnlyPlainFileNames() {
        let songs = LyricSides.parseIndex(Self.index)
        #expect(songs.map(\.file) == ["1-2-abc.ttml", "1-2-other.ttml"])
        #expect(songs[0].artists == ["ada", "ben"])
    }

    @Test func titleWithGuestIsTheSameSong() {
        #expect(LyricSides.plainTitle("Two Rivers (feat. Ben)") == "tworivers")
        #expect(LyricSides.plainTitle("Two Rivers ft. Ben") == "tworivers")
        #expect(LyricSides.plainTitle("Two Rivers (Live)") == "tworiverslive")
    }

    @Test func listIsFetchedOnceAndKept() async {
        let server = Server(), folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = LyricSides(fetch: { await server.answer($0) }, folder: folder)
        #expect(await first.lines(title: "Two Rivers (feat. Ben)", artist: "Ada & Ben")?.count == 3)
        #expect(await first.lines(title: "Unknown", artist: "Ada") == nil)
        let second = LyricSides(fetch: { await server.answer($0) }, folder: folder)
        #expect(await second.lines(title: "Two Rivers", artist: "Somebody") == nil)
        #expect(await server.asked == ["raw-lyrics-index.jsonl", "1-2-abc.ttml"])
    }

    @Test func sidesKeepTheTimesThatAreShown() {
        let known = LyricSides.parse(Self.song)
        let shown: [LyricsService.LyricLine] = [
            .init(time: 10.1, text: "Down by the river (river)"), .init(time: 20, text: ""),
            .init(time: 62, text: "I wait"), .init(time: 63, text: "I wait for you"), .init(time: 70, text: "Together, now!"),
        ]
        let placed = LyricSides.apply(known, to: shown)
        #expect(placed?.map(\.time) == shown.map(\.time))
        #expect(placed?.map(\.isSecond) == [false, false, false, true, false])
        #expect(LyricSides.apply(known, to: [.init(time: 1, text: "Something else"), .init(time: 5, text: "entirely")]) == nil)
    }

    @MainActor @Test func wordsComeFirstAndSidesFollow() async {
        let server = Server(), folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let record = #"{"trackName":"Two Rivers","artistName":"Ada","duration":80,"syncedLyrics":"[00:10.00] Down by the river\n[01:02.00] I wait for you"}"#
        let service = LyricsService(fetch: { ($0.url?.path == "/api/get" ? 200 : 404, Data(record.utf8)) },
                                    sides: LyricSides(fetch: { await server.answer($0) }, folder: folder))
        service.update(isEnabled: true, nowPlaying: NowPlaying(title: "Two Rivers", artist: "Ada, Ben", album: "", bundleID: "com.apple.Music", isPlaying: true, duration: 80, elapsed: 0, timestamp: .now))
        for _ in 0..<100 {
            if case .synced(let lines) = service.state, lines.contains(where: \.isSecond) { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(service.state == .synced([.init(time: 10, text: "Down by the river"), .init(time: 62, text: "I wait for you", isSecond: true)]))
    }
}
