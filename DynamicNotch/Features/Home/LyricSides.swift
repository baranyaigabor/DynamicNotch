import Foundation

/// Who sings which line, for songs with several singers. From the AMLL TTML DB
/// (https://github.com/amll-dev/amll-ttml-db, public domain), where volunteers mark it by hand. Songs that are
/// not in there stay on one side: guessing would be wrong too often.
/// The list of songs is fetched once a week and searched here, so nothing is sent about what is playing
/// but the request for a file that is known to exist.
actor LyricSides {
    struct Line: Equatable, Sendable { var time: Double; var text: String; var isSecond: Bool }
    struct Song: Equatable, Sendable { var title: String; var artists: Set<String>; var file: String }

    private let fetch: LyricsService.Fetch
    private let folder: URL
    private var songs: [String: [Song]]?
    private var failed = Date.distantPast

    private static let base = "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/"
    private static let week: TimeInterval = 7 * 24 * 3600

    init(fetch: @escaping LyricsService.Fetch = LyricsService.liveFetch,
         folder: URL = URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? "DynamicNotch")) {
        self.fetch = fetch
        self.folder = folder
    }

    /// Nil when the song is unknown or everybody sings on one side.
    func lines(title: String, artist: String) async -> [Line]? {
        let artists = Set(LyricsService.artists(artist))
        guard !artists.isEmpty, let songs = await index() else { return nil }
        // Newer versions come later and are corrections. Two are enough.
        let matches = (songs[Self.plainTitle(title)] ?? []).filter { !$0.artists.isDisjoint(with: artists) }.suffix(2).reversed()
        for song in matches {
            guard let data = await load("raw-lyrics/" + song.file) else { continue }
            let lines = Self.parse(data)
            if lines.contains(where: \.isSecond), lines.contains(where: { !$0.isSecond }) { return lines }
        }
        return nil
    }

    private func load(_ path: String) async -> Data? {
        guard let url = URL(string: Self.base + path) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpShouldHandleCookies = false
        guard let answer = try? await fetch(request), answer.status == 200, answer.body.count < 12_000_000 else { return nil }
        return answer.body
    }

    private func index() async -> [String: [Song]]? {
        if let songs { return songs }
        let file = folder.appending(path: "singers.jsonl")
        let age = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { Date.now.timeIntervalSince($0) } ?? .infinity
        var data = age < Self.week ? try? Data(contentsOf: file) : nil
        // Without a connection it is not asked for again with every song.
        if data == nil, Date.now.timeIntervalSince(failed) > 600 {
            data = await load("metadata/raw-lyrics-index.jsonl")
            if let data {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            } else {
                failed = .now
            }
        }
        guard let data = data ?? (try? Data(contentsOf: file)) else { return nil }
        songs = Dictionary(grouping: Self.parseIndex(data), by: \.title)
        return songs
    }

    // MARK: Reading

    /// "Closer (feat. Halsey)" and "Closer" are the same song.
    static func plainTitle(_ title: String) -> String {
        plain(title.replacing(/(?i)\s*[\(\[]\s*(?:feat|ft|featuring|with)\b[^\)\]]*[\)\]]|\s+(?:feat|ft)\.\s.*$/, with: ""))
    }

    static func plain(_ text: String) -> String {
        String(text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber })
    }

    /// One song per line: `{"metadata":[["musicName",["…"]],…],"rawLyricFile":"….ttml"}`
    static func parseIndex(_ data: Data) -> [Song] {
        data.split(separator: UInt8(ascii: "\n")).flatMap { line -> [Song] in
            guard let entry = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let file = entry["rawLyricFile"] as? String,
                  file.wholeMatch(of: /[\w.-]+\.ttml/) != nil, let pairs = entry["metadata"] as? [[Any]] else { return [] }
            func values(_ key: String) -> [String] { pairs.first { $0.first as? String == key }?.last as? [String] ?? [] }
            let artists = Set(values("artists").flatMap(LyricsService.artists))
            return Set(values("musicName").map(plainTitle)).filter { !$0.isEmpty }.map { Song(title: $0, artists: artists, file: file) }
        }
    }

    static func parse(_ data: Data) -> [Line] {
        let reader = Reader(), parser = XMLParser(data: data)
        parser.delegate = reader
        return parser.parse() ? reader.lines : []
    }

    /// Reads the lines of a TTML file. Backing vocals and translations are left out.
    private final class Reader: NSObject, XMLParserDelegate {
        var lines: [Line] = []
        private var current: Line?
        /// How deep inside a part that is left out.
        private var skipped = 0

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if name == "p" {
                // v1 leads and v1000 is everybody together. Both stand on the left, as in Apple Music.
                let agent = attributes["ttm:agent"] ?? "v1"
                current = Line(time: Self.seconds(attributes["begin"] ?? ""), text: "", isSecond: agent != "v1" && agent != "v1000")
            } else if skipped > 0 || attributes["ttm:role"] != nil {
                skipped += 1
            }
        }

        func parser(_ parser: XMLParser, foundCharacters text: String) { if skipped == 0 { current?.text += text } }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "p" {
                if let current { lines.append(current) }
                current = nil
            } else if skipped > 0 {
                skipped -= 1
            }
        }

        /// "1:02.5", "00:01:02.500" or "62.5"
        private static func seconds(_ text: String) -> Double { text.split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) } }
    }

    // MARK: Matching

    /// Puts the lines that are shown on the sides that `known` has them on. The times stay as they are.
    /// Nil when the two do not look like the same song.
    static func apply(_ known: [Line], to lines: [LyricsService.LyricLine]) -> [LyricsService.LyricLine]? {
        let candidates = known.map { (line: $0, text: plain($0.text)) }.filter { !$0.text.isEmpty }
        let sides = lines.map { line -> Bool? in
            let text = plain(line.text), whole = plain(line.text.replacing(/\([^)]*\)/, with: ""))
            guard !text.isEmpty else { return nil }
            // One source may break a line where the other goes on.
            func fits(_ other: String) -> Bool {
                if other == text || other == whole { return true }
                let (short, long) = other.count < text.count ? (other, text) : (text, other)
                return short.count >= 8 && long.contains(short)
            }
            return candidates.filter { fits($0.text) }.min { abs($0.line.time - line.time) < abs($1.line.time - line.time) }?.line.isSecond
        }
        let sung = lines.count { !plain($0.text).isEmpty }
        guard sung > 0, sides.count(where: { $0 != nil }) * 10 >= sung * 6 else { return nil }
        // A line that is unknown goes on where the one before was.
        var side = false
        let placed = zip(lines, sides).map { line, known in
            side = known ?? side
            return LyricsService.LyricLine(time: line.time, text: line.text, isSecond: side)
        }
        return placed.contains(where: \.isSecond) ? placed : nil
    }
}
