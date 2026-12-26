import Foundation
import Observation

/// Synced lyrics from LRCLIB (https://lrclib.net/docs). Only music players are looked up, so
/// browser and video titles never leave the Mac. A request carries title, artist, album and duration.
@MainActor @Observable
final class LyricsService {
    enum State: Equatable, Sendable {
        case off, loading, synced([LyricLine]), plain(String), unavailable
    }

    struct LyricLine: Equatable, Sendable {
        let time: Double
        let text: String
        /// Sung by the second of two singers, so it stands on the right.
        var isSecond = false
    }

    /// Returns the HTTP status and body. Throws only when no answer arrived.
    typealias Fetch = @Sendable (URLRequest) async throws -> (status: Int, body: Data)

    private(set) var state = State.off
    var hasText: Bool {
        switch state {
        case .synced, .plain: true
        case .off, .loading, .unavailable: false
        }
    }

    @ObservationIgnored private let fetch: Fetch
    @ObservationIgnored private var current: Key?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cache: [Key: State] = [:]
    @ObservationIgnored private var cacheOrder: [Key] = []

    private static let cacheLimit = 20
    nonisolated static let musicPlayers: Set<String> = [
        "com.apple.Music", "com.spotify.client", "com.tidal.desktop", "com.deezer.deezer-desktop",
    ]

    @ObservationIgnored private let sides: LyricSides?

    /// Without `sides` all lines stay on the left.
    init(fetch: @escaping Fetch = LyricsService.liveFetch, sides: LyricSides? = nil) {
        self.fetch = fetch
        self.sides = sides
    }

    /// Call on every media or setting change. Does work only when the track or the switch changes.
    func update(isEnabled: Bool, nowPlaying: NowPlaying?) {
        let next = isEnabled ? nowPlaying.flatMap(Self.key(for:)) : nil
        guard next != current else { return }
        current = next
        task?.cancel()
        task = nil
        guard let key = next, let item = nowPlaying else {
            state = .off
            return
        }
        guard Self.isMusicPlayer(key.bundleID) else {
            state = .unavailable
            return
        }
        if let known = cache[key] {
            state = known
            return
        }
        state = .loading
        let query = Query(title: item.title, artist: item.artist, album: item.album, duration: item.duration)
        let fetch = self.fetch, sides = self.sides
        task = Task { [weak self] in
            let result = await Self.lookup(query, fetch: fetch)
            guard let self, !Task.isCancelled else { return }
            self.finish(key, result)
            // The words are there already, who sings them may take a moment longer.
            guard case .synced(let lines) = result, let known = await sides?.lines(title: item.title, artist: item.artist),
                  let placed = LyricSides.apply(known, to: lines), !Task.isCancelled else { return }
            self.finish(key, .synced(placed))
        }
    }

    /// `result` is nil when the network failed. Failures are never cached.
    private func finish(_ key: Key, _ result: State?) {
        if let result { remember(key, result) }
        guard current == key else { return }   // Stale: the track or the switch changed meanwhile.
        state = result ?? .unavailable         // Shown as "No lyrics"; the next change retries.
    }

    private func remember(_ key: Key, _ value: State) {
        if cache.updateValue(value, forKey: key) == nil { cacheOrder.append(key) }
        if cacheOrder.count > Self.cacheLimit { cache[cacheOrder.removeFirst()] = nil }
    }

    #if DEBUG
    /// Invented text for snapshots. Stays until the track changes.
    func loadPreview(_ preview: State, for item: NowPlaying) { current = Self.key(for: item); state = preview }
    #endif

    // MARK: Lookup

    nonisolated static func isMusicPlayer(_ bundleID: String?) -> Bool {
        bundleID.map { musicPlayers.contains($0) } ?? false
    }

    /// `nil` means the network failed. `.unavailable` means LRCLIB has no usable lyrics.
    private nonisolated static func lookup(_ query: Query, fetch: Fetch) async -> State? {
        do {
            var exact: State?
            if !query.artist.isEmpty, let url = getURL(query) {
                let (status, body) = try await fetch(request(url))
                if status == 200 {
                    let found = answer(for: try JSONDecoder().decode(Record.self, from: body))
                    if found != .unavailable { exact = found }
                } else if status != 404 {
                    return nil
                }
            }
            if let url = searchURL(query) {
                let (status, body) = try await fetch(request(url))
                switch status {
                case 200:
                    let records = try JSONDecoder().decode([Record].self, from: body)
                    if let found = exact ?? bestMatch(records, for: query).map(answer) { return agreed(found, with: records, for: query) }
                case 404:
                    break
                default:
                    return exact.map(tidied)
                }
            }
            return exact.map(tidied) ?? .unavailable
        } catch {
            return nil
        }
    }

    nonisolated static func getURL(_ query: Query) -> URL? {
        var items = [URLQueryItem(name: "track_name", value: query.title), URLQueryItem(name: "artist_name", value: query.artist)]
        if !query.album.isEmpty { items.append(URLQueryItem(name: "album_name", value: query.album)) }
        if let seconds = durationParameter(query.duration) { items.append(URLQueryItem(name: "duration", value: seconds)) }
        return endpoint("/api/get", items)
    }

    nonisolated static func searchURL(_ query: Query) -> URL? {
        var items = [URLQueryItem(name: "track_name", value: query.title)]
        // Players join several artists into one string, LRCLIB often lists only the first.
        if let artist = artists(query.artist).first { items.append(URLQueryItem(name: "artist_name", value: artist)) }
        return endpoint("/api/search", items)
    }

    /// LRCLIB accepts whole seconds from 1 to 3600.
    private nonisolated static func durationParameter(_ duration: Double) -> String? {
        let seconds = Int(duration.rounded())
        return (1...3600).contains(seconds) ? String(seconds) : nil
    }

    /// Values are fully percent-encoded, so a "+" or "&" in a title cannot change the query.
    private nonisolated static func endpoint(_ path: String, _ items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "lrclib.net"
        components.path = path
        components.percentEncodedQueryItems = items.map {
            URLQueryItem(name: $0.name, value: $0.value?.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        }
        return components.url
    }

    private nonisolated static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("DynamicNotch", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpShouldHandleCookies = false
        return request
    }

    /// No cookies, no disk cache. The in-memory cache above is the only one.
    nonisolated static let liveFetch: Fetch = { request in
        let (data, response) = try await LyricsService.session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        return URLSession(configuration: configuration)
    }()

    // MARK: Records

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private nonisolated static func hasLyrics(_ record: Record) -> Bool {
        record.instrumental != true && (!(record.syncedLyrics ?? "").isEmpty || !(record.plainLyrics ?? "").isEmpty)
    }

    /// Synced lyrics win. Plain text is the fallback. Anything else is unavailable.
    private nonisolated static func answer(for record: Record) -> State {
        let lines = parseLRC(record.syncedLyrics ?? "")
        if !lines.isEmpty { return .synced(lines) }
        let plain = (record.plainLyrics ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return plain.isEmpty ? .unavailable : .plain(plain)
    }

    /// The title must match and, when known, at least one artist: another song may share the title.
    private nonisolated static func bestMatch(_ records: [Record], for query: Query) -> Record? {
        let title = normalize(query.title)
        var best: (score: Int, record: Record)?
        for record in records where hasLyrics(record) && normalize(record.trackName ?? "") == title {
            let wanted = Set(artists(query.artist)), found = Set(artists(record.artistName ?? ""))
            guard wanted.isEmpty || !wanted.isDisjoint(with: found) else { continue }
            var score = wanted == found ? 1 : 0
            if let duration = record.duration, query.duration > 0, abs(duration - query.duration) <= 2 { score += 2 }
            if score > (best?.score ?? -1) { best = (score, record) }
        }
        return best?.record
    }

    // MARK: Timing

    /// Volunteers time these lyrics by hand, and versions of one song differ by up to half a second, early
    /// and late. Each line gets the middle of what independent versions for the same recording say.
    private nonisolated static func agreed(_ state: State, with records: [Record], for query: Query) -> State {
        guard case .synced(let lines) = state else { return state }
        let title = normalize(query.title), wanted = Set(artists(query.artist))
        let others = records.filter { record in
            guard normalize(record.trackName ?? "") == title, let duration = record.duration, abs(duration - query.duration) <= 3 else { return false }
            return wanted.isEmpty || !wanted.isDisjoint(with: Set(artists(record.artistName ?? "")))
        }
        return .synced(tidy(agree(lines, with: others.map { parseLRC($0.syncedLyrics ?? "") })))
    }

    private nonisolated static func tidied(_ state: State) -> State {
        if case .synced(let lines) = state { .synced(tidy(lines)) } else { state }
    }

    nonisolated static func agree(_ lines: [LyricLine], with versions: [[LyricLine]]) -> [LyricLine] {
        func plain(_ text: String) -> String { String(normalize(text).filter { $0.isLetter || $0.isNumber }) }
        let texts = lines.map { plain($0.text) }
        // For each version the times of the lines it has word for word at about the same place.
        var opinions: [[Double?]] = [lines.map(\.time)]
        for version in versions {
            let known = version.map { (time: $0.time, text: plain($0.text)) }
            let times = zip(lines, texts).map { line, text -> Double? in
                text.isEmpty ? nil : known.filter { $0.text == text && abs($0.time - line.time) <= 1.5 }.min { abs($0.time - line.time) < abs($1.time - line.time) }?.time
            }
            guard times.count(where: { $0 != nil }) * 2 >= texts.count(where: { !$0.isEmpty }) else { continue }
            // Most entries are copies of each other, and a copy is no second opinion.
            let isCopy = opinions.contains { opinion in
                median(zip(opinion, times).compactMap { a, b in a.flatMap { a in b.map { abs(a - $0) } } }).map { $0 < 0.06 } ?? true
            }
            if !isCopy { opinions.append(times) }
        }
        guard opinions.count > 1 else { return lines }
        let shifts = lines.indices.map { index -> Double? in
            let times = opinions.compactMap { $0[index] }
            return times.count > 1 ? median(times).map { $0 - lines[index].time } : nil
        }
        var last = 0.0
        return lines.indices.map { index in
            // A line that no other version has moves along with the nearest one that does.
            let shift = shifts[index] ?? shifts.indices.filter { shifts[$0] != nil }.min { abs($0 - index) < abs($1 - index) }.flatMap { shifts[$0] } ?? 0
            last = max(last, lines[index].time + shift)
            return LyricLine(time: last, text: lines[index].text)
        }
    }

    /// Drops empty lines that only mark a breath. The dots are for real instrumental breaks.
    nonisolated static func tidy(_ lines: [LyricLine]) -> [LyricLine] {
        lines.indices.filter { index in
            !lines[index].text.isEmpty || !lines.indices.contains(index + 1) || lines[index + 1].time - lines[index].time >= 4
        }.map { lines[$0] }
    }

    private nonisolated static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    /// "A, B & C feat. D" becomes ["a", "b", "c", "d"].
    nonisolated static func artists(_ text: String) -> [String] {
        normalize(text).replacing(/\s+(?:feat\.?|ft\.?|featuring|with|x)\s+|\s*[,&;]\s*/, with: "\u{0}")
            .split(separator: "\u{0}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private nonisolated static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }

    private static func key(for item: NowPlaying) -> Key? {
        guard !item.title.isEmpty else { return nil }
        return Key(title: item.title, artist: item.artist, bundleID: item.bundleID)
    }

    private struct Key: Hashable, Sendable {
        let title: String
        let artist: String
        let bundleID: String?
    }

    /// What LRCLIB needs to find a track.
    struct Query: Equatable, Sendable {
        let title: String
        let artist: String
        let album: String
        let duration: Double
    }

    // MARK: LRC

    /// Parses `[mm:ss]`, `[mm:ss.xx]` and `[mm:ss.xxx]` stamps. A line may carry several stamps.
    /// Metadata tags such as `[ar:…]` and `[offset:…]` are ignored. Output is sorted by time.
    nonisolated static func parseLRC(_ text: String) -> [LyricLine] {
        var entries: [(time: Double, order: Int, text: String)] = []
        for raw in text.split(whereSeparator: \.isNewline) {
            var rest = raw
            var times: [Double] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]"),
                  let time = timestamp(rest[rest.index(after: rest.startIndex)..<close]) {
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }
            let content = String(rest).trimmingCharacters(in: .whitespaces)
            for time in times { entries.append((time, entries.count, content)) }
        }
        return entries
            .sorted { ($0.time, $0.order) < ($1.time, $1.order) }
            .map { LyricLine(time: $0.time, text: $0.text) }
    }

    private nonisolated static func timestamp(_ text: Substring) -> Double? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Int(parts[0]), minutes >= 0,
              let seconds = Double(parts[1]), seconds >= 0, seconds < 60 else { return nil }
        return Double(minutes) * 60 + seconds
    }

    /// Index of the last line that started at or before `time`, or nil before the first line.
    nonisolated static func lineIndex(in lines: [LyricLine], at time: Double) -> Int? {
        var low = 0, high = lines.count - 1, found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }
}
