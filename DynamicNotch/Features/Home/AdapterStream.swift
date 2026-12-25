import CoreGraphics
import Foundation
import ImageIO

struct NowPlaying: Equatable, Sendable {
    enum Repeat: Int, Sendable { case off = 1, track, playlist }

    var title = ""
    var artist = ""
    var album = ""
    var bundleID: String?
    /// PID of the app that owns the session, from the stream. Nil when unknown.
    var processIdentifier: Int?
    /// macOS delivers media commands to the elected player only, whichever one we show.
    var isElected = true
    var isPlaying = false
    var duration: Double = 0
    var elapsed: Double = 0
    var timestamp = Date.distantPast
    var rate: Double = 1
    var isLiked = false
    var repeatMode: Repeat = .off
    /// Enabled MediaRemote command IDs. Empty means the player did not say.
    var commands: Set<Int> = []

    func elapsed(at date: Date) -> Double {
        let running = isPlaying && timestamp != .distantPast ? date.timeIntervalSince(timestamp) * (rate > 0 ? rate : 1) : 0
        let value = max(0, elapsed + running)
        return duration > 0 ? min(value, duration) : value
    }

    static let scriptable: Set<String> = ["com.apple.Music", "com.spotify.client"]

    /// False when a command would end up in a different app.
    var isControllable: Bool { isElected || bundleID.map(Self.scriptable.contains) ?? false }

    func supports(_ command: MediaCommand) -> Bool { isControllable && (commands.isEmpty || commands.contains(command.rawValue)) }

    /// The explicit command that flips the displayed state. Never MRCommand 2 (toggle),
    /// which inverts when the displayed state is stale.
    var playPauseCommand: MediaCommand { isPlaying ? .pause : .play }
}

enum MediaCommand: Int, Sendable {
    case play = 0, pause = 1, toggle = 2, next = 4, previous = 5, like = 21, seek = 24
}

enum ArtworkUpdate: Sendable { case unchanged, removed, image(CGImage) }

struct AdapterUpdate: Sendable {
    var nowPlaying: NowPlaying?
    var artwork: ArtworkUpdate
}

/// Splits the adapter's stdout into lines and folds its diffs into full snapshots.
/// Confined to the pipe's serial read handler.
final class AdapterStreamDecoder: @unchecked Sendable {
    private var buffer = Data()
    private var payload: [String: Any] = [:]
    static let artworkPixels = 240

    func feed(_ chunk: Data) -> [AdapterUpdate] {
        buffer.append(chunk)
        var updates: [AdapterUpdate] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            if let update = decode(buffer[buffer.startIndex..<newline]) { updates.append(update) }
            // Copy, so the large artwork line is really freed.
            buffer = Data(buffer[buffer.index(after: newline)...])
        }
        return updates
    }

    private func decode(_ line: Data) -> AdapterUpdate? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "data",
              var changes = object["payload"] as? [String: Any] else { return nil }
        let isDiff = object["diff"] as? Bool ?? false

        var artwork: ArtworkUpdate = isDiff ? .unchanged : .removed
        if let value = changes.removeValue(forKey: "artworkData") {
            artwork = (value as? String).flatMap(Self.decodeArtwork).map(ArtworkUpdate.image) ?? .removed
        }
        if isDiff {
            for (key, value) in changes { payload[key] = value is NSNull ? nil : value }
        } else {
            payload = changes.filter { !($0.value is NSNull) }
        }
        return AdapterUpdate(nowPlaying: Self.snapshot(payload), artwork: artwork)
    }

    private static func snapshot(_ p: [String: Any]) -> NowPlaying? {
        guard let title = p["title"] as? String, !title.isEmpty else { return nil }
        func seconds(_ key: String) -> Double { ((p[key] as? NSNumber)?.doubleValue ?? 0) / 1_000_000 }
        let commands = (p["supportedCommands"] as? [[String: Any]] ?? []).compactMap { entry -> Int? in
            entry["enabled"] as? Bool == false ? nil : entry["id"] as? Int
        }
        let epoch = seconds("timestampEpochMicros")
        return NowPlaying(
            title: title,
            artist: p["artist"] as? String ?? "",
            album: p["album"] as? String ?? "",
            bundleID: p["parentApplicationBundleIdentifier"] as? String ?? p["bundleIdentifier"] as? String,
            processIdentifier: (p["processIdentifier"] as? NSNumber).map(\.intValue).flatMap { $0 > 0 ? $0 : nil },
            isElected: p["elected"] as? Bool ?? true,
            isPlaying: p["playing"] as? Bool ?? false,
            duration: seconds("durationMicros"),
            elapsed: seconds("elapsedTimeMicros"),
            timestamp: epoch > 0 ? Date(timeIntervalSince1970: epoch) : .distantPast,
            rate: (p["playbackRate"] as? NSNumber)?.doubleValue ?? 1,
            isLiked: p["isLiked"] as? Bool ?? false,
            repeatMode: (p["repeatMode"] as? Int).flatMap(NowPlaying.Repeat.init) ?? .off,
            commands: Set(commands)
        )
    }

    /// Decodes straight to display size, the full-resolution cover never stays in memory.
    static func decodeArtwork(_ base64: String) -> CGImage? {
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: artworkPixels,
        ] as CFDictionary)
    }
}
