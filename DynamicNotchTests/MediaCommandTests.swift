import Foundation
import Testing
@testable import DynamicNotch

struct MediaCommandTests {
    private func line(_ json: String) -> Data { Data((json + "\n").utf8) }

    @Test func playPauseUsesExplicitCommandsNotToggle() {
        #expect(MediaCommand.play.rawValue == 0)
        #expect(MediaCommand.pause.rawValue == 1)
        #expect(NowPlaying(title: "A", isPlaying: true).playPauseCommand == .pause)
        #expect(NowPlaying(title: "A", isPlaying: false).playPauseCommand == .play)
    }

    @Test func streamKeepsTheProcessIdentifier() throws {
        let decoder = AdapterStreamDecoder()
        let item = try #require(decoder.feed(line(#"{"type":"data","diff":false,"payload":{"title":"A","processIdentifier":4242,"parentApplicationBundleIdentifier":"com.example.player"}}"#)).first?.nowPlaying)
        #expect(item.processIdentifier == 4242)
        #expect(item.bundleID == "com.example.player")
    }

    @Test func missingOrZeroProcessIdentifierIsNil() throws {
        let decoder = AdapterStreamDecoder()
        let zero = try #require(decoder.feed(line(#"{"type":"data","diff":false,"payload":{"title":"A","processIdentifier":0}}"#)).first?.nowPlaying)
        #expect(zero.processIdentifier == nil)
        let absent = try #require(decoder.feed(line(#"{"type":"data","diff":false,"payload":{"title":"B"}}"#)).first?.nowPlaying)
        #expect(absent.processIdentifier == nil)
    }
}
