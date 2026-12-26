import AppKit
import os

/// Now playing data for every app. A long-lived `mediaremote-adapter` process pushes
/// changes over stdout. If it cannot run, Music and Spotify notifications take over.
@MainActor @Observable
final class MediaRemoteService {
    private(set) var nowPlaying: NowPlaying?
    private(set) var artwork: CGImage?
    private(set) var sourceIcon: NSImage?
    private(set) var isFallback = false

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var restart: Task<Void, Never>?
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var running = false
    @ObservationIgnored private var fallbackTokens: [NSObjectProtocol] = []
    @ObservationIgnored private var iconBundleID: String?
    @ObservationIgnored private let log = Logger(subsystem: "com.dynamicnotch.app", category: "media")

    private static let musicID = "com.apple.Music", spotifyID = "com.spotify.client"

    func start() {
        guard !running else { return }
        running = true
        failures = 0
        launchStream()
    }

    func stop() {
        guard running else { return }
        running = false
        restart?.cancel()
        endStream()
        fallbackTokens.forEach(DistributedNotificationCenter.default().removeObserver)
        fallbackTokens = []
        isFallback = false
        publish(nil, artwork: .removed)
    }

    // MARK: Stream

    private static let adapterPaths: (script: String, framework: String)? = {
        guard let script = Bundle.main.path(forResource: "mediaremote-adapter", ofType: "pl"),
              let frameworks = Bundle.main.privateFrameworksPath else { return nil }
        return (script, frameworks + "/MediaRemoteAdapter.framework")
    }()

    /// Follows whatever is audible, see Vendor/ActivePlayer.m.
    private static func activePlayer() -> Process? {
        guard let paths = adapterPaths, let script = Bundle.main.path(forResource: "active-player", ofType: "pl") else { return nil }
        return perl([script, paths.framework])
    }

    private static func adapter(_ arguments: [String]) -> Process? {
        guard let paths = adapterPaths else { return nil }
        return perl([paths.script, paths.framework] + arguments)
    }

    private static func perl(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
        // ParentWatch.m ends the adapter together with this process, even after a crash.
        process.environment = ProcessInfo.processInfo.environment.merging(["DYNAMICNOTCH_PARENT_PID": String(getpid())]) { $1 }
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return process
    }

    private func launchStream() {
        // The upstream stream follows the elected player only, but is a safe second choice.
        guard let process = failures < 2 ? Self.activePlayer() : Self.adapter(["stream", "--micros", "--debounce=80"]) else { return startFallback() }
        let pipe = Pipe(), decoder = AdapterStreamDecoder()
        process.standardOutput = pipe
        pipe.fileHandleForReading.readabilityHandler = { @Sendable [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { handle.readabilityHandler = nil; return }
            for update in decoder.feed(data) {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.receive(update) }
                }
            }
        }
        process.terminationHandler = { @Sendable [weak self] ended in
            let id = ObjectIdentifier(ended)
            DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.streamEnded(id) } }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            log.error("Adapter failed to launch: \(error.localizedDescription, privacy: .public)")
            startFallback()
        }
    }

    private func endStream() {
        guard let process else { return }
        self.process = nil
        (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        process.terminate()
    }

    private func receive(_ update: AdapterUpdate) {
        guard running, process != nil else { return }
        failures = 0
        publish(update.nowPlaying, artwork: update.artwork)
    }

    /// The process only ends on a crash. Retry with growing delays, then fall back.
    private func streamEnded(_ id: ObjectIdentifier) {
        guard running, let process, ObjectIdentifier(process) == id else { return }
        self.process = nil
        failures += 1
        log.error("Adapter exited, attempt \(self.failures)")
        guard failures < 5 else { return startFallback() }
        restart = Task { [weak self, failures] in
            try? await Task.sleep(for: .seconds(1 << failures))
            guard !Task.isCancelled, let self, self.running else { return }
            self.launchStream()
        }
    }

    private func publish(_ new: NowPlaying?, artwork update: ArtworkUpdate) {
        if new != nowPlaying { nowPlaying = new }
        switch update {
        case .image(let image): artwork = image
        case .removed: if artwork != nil { artwork = nil }
        case .unchanged: break
        }
        if new?.bundleID != iconBundleID {
            iconBundleID = new?.bundleID
            sourceIcon = new?.bundleID.flatMap(Self.smallIcon)
        }
        onChange?()
    }

    /// App icons carry 1024 px representations, so redraw the one size we need.
    private static func smallIcon(_ bundleID: String) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 56, pixelsHigh: 56, bitsPerSample: 8,
                                            samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        icon.draw(in: CGRect(x: 0, y: 0, width: 56, height: 56))
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: CGSize(width: 28, height: 28))
        image.addRepresentation(bitmap)
        return image
    }

    // MARK: Commands

    /// Sends an explicit play (0) or pause (1) to the displayed player. The displayed
    /// state picks the command, so a stale state can no longer flip it back.
    func togglePlayPause() {
        guard var item = nowPlaying else { return }
        // Commanding it would pause or start another app instead, so bring it to the front.
        guard item.isControllable else { return openSource() }
        let command = item.playPauseCommand
        // Freeze or restart the clock right away, the stream's next real value overrides this.
        let now = Date()
        item.elapsed = item.elapsed(at: now)
        item.timestamp = now
        item.isPlaying = command == .play
        nowPlaying = item
        onChange?()
        send(command, script: command == .play ? "play" : "pause")
    }

    func next() { send(.next, script: "next track") }
    func previous() { send(.previous, script: "previous track") }

    func seek(to seconds: Double) {
        guard var item = nowPlaying else { return }
        item.elapsed = seconds
        item.timestamp = Date()
        nowPlaying = item
        if usesScript { tell("set player position to \(Int(seconds))") } else { run(["seek", String(Int(seconds * 1_000_000))]) }
    }

    func cycleRepeat() {
        guard var item = nowPlaying else { return }
        item.repeatMode = switch item.repeatMode { case .off: .playlist; case .playlist: .track; case .track: .off }
        nowPlaying = item
        if !usesScript { run(["repeat", String(item.repeatMode.rawValue)]) }
    }

    var canLike: Bool {
        guard let item = nowPlaying else { return false }
        return item.isElected && item.commands.contains(MediaCommand.like.rawValue) || item.bundleID == Self.musicID
    }

    func toggleLike() {
        guard var item = nowPlaying, canLike else { return }
        let viaMusic = !item.isElected || !item.commands.contains(MediaCommand.like.rawValue)
        item.isLiked.toggle()
        nowPlaying = item
        if viaMusic { tell("set favorited of current track to \(item.isLiked)") } else { run(["send", String(MediaCommand.like.rawValue)]) }
    }

    func openSource() {
        guard let id = nowPlaying?.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// Music and Spotify can be addressed directly when macOS elected another player.
    private var usesScript: Bool { isFallback || nowPlaying?.isElected == false }

    private func send(_ command: MediaCommand, script: String) {
        if usesScript { tell(script) } else { run(["send", String(command.rawValue)]) }
    }

    private func run(_ arguments: [String]) {
        do { try Self.adapter(arguments)?.run() } catch {
            log.error("Media command failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Fallback

    private func startFallback() {
        guard running, !isFallback else { return }
        isFallback = true
        log.notice("Using Music/Spotify notifications instead of the adapter")
        for (name, id) in [("com.apple.Music.playerInfo", Self.musicID), ("com.spotify.client.PlaybackStateChanged", Self.spotifyID)] {
            fallbackTokens.append(DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(name), object: nil, queue: .main
            ) { [weak self] note in
                let item = Self.fallbackItem(note.userInfo ?? [:], bundleID: id)
                MainActor.assumeIsolated { self?.publish(item, artwork: .removed) }
            })
        }
    }

    nonisolated private static func fallbackItem(_ info: [AnyHashable: Any], bundleID: String) -> NowPlaying? {
        guard let title = info["Name"] as? String, let state = info["Player State"] as? String, state != "Stopped" else { return nil }
        let milliseconds = (info["Total Time"] ?? info["Duration"]) as? NSNumber
        return NowPlaying(title: title, artist: info["Artist"] as? String ?? "", album: info["Album"] as? String ?? "",
                          bundleID: bundleID, isPlaying: state == "Playing", duration: (milliseconds?.doubleValue ?? 0) / 1000,
                          elapsed: (info["Playback Position"] as? NSNumber)?.doubleValue ?? 0, timestamp: Date())
    }

    private func tell(_ command: String) {
        guard let id = nowPlaying?.bundleID, [Self.musicID, Self.spotifyID].contains(id) else { return }
        Task { _ = await Self.appleScript("tell application id \"\(id)\" to \(command)") }
    }

    /// osascript keeps a slow or prompting player off the main thread.
    nonisolated private static func appleScript(_ source: String) async -> String? {
        await withCheckedContinuation { continuation in
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { @Sendable ended in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: ended.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil)
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
            }
        }
    }

    #if DEBUG
    func loadPreview(_ item: NowPlaying?, artwork: CGImage?) {
        publish(item, artwork: artwork.map(ArtworkUpdate.image) ?? .removed)
    }
    #endif
}
