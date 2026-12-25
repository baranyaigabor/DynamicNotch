import SwiftUI

struct NowPlayingView: View {
    @Environment(AppServices.self) private var services
    @Binding var showsOutputs: Bool

    private var media: MediaRemoteService { services.media }

    var body: some View {
        content
            .onAppear(perform: updateLyrics)
            .onChange(of: media.nowPlaying) { _, _ in updateLyrics() }
            .onChange(of: services.settings.onlineLyrics) { _, _ in updateLyrics() }
    }

    @ViewBuilder private var content: some View {
        if let item = media.nowPlaying {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    artwork
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                        if !item.artist.isEmpty {
                            Text(item.artist).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                        }
                        lyricsRow(item)
                    }
                    Spacer(minLength: 0)
                }
                SeekBar(item: item) { media.seek(to: $0) }
                controls(item)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "music.note").font(.system(size: 26)).foregroundStyle(.tertiary)
                Text(services.settings.media ? "Nothing playing" : "Now Playing is off")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var artwork: some View {
        Button { media.openSource() } label: {
            ArtworkView(image: media.artwork, size: 76, radius: 12)
                .overlay(alignment: .bottomTrailing) {
                    if let icon = media.sourceIcon {
                        Image(nsImage: icon).resizable().frame(width: 26, height: 26).offset(x: 6, y: 6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open player")
    }

    @ViewBuilder private func lyricsRow(_ item: NowPlaying) -> some View {
        switch services.lyrics.state {
        case .synced(let lines): LyricLineView(lines: lines, item: item)
        case .plain: Label("Lyrics available", systemImage: "quote.bubble.fill").modifier(LyricsStyle())
        case .unavailable where services.settings.onlineLyrics && LyricsService.isMusicPlayer(item.bundleID):
            Label("No lyrics", systemImage: "quote.bubble").modifier(LyricsStyle())
        case .off, .loading, .unavailable: EmptyView()
        }
    }

    private func updateLyrics() {
        services.lyrics.update(isEnabled: services.settings.onlineLyrics, nowPlaying: media.nowPlaying)
    }

    private func controls(_ item: NowPlaying) -> some View {
        HStack(spacing: 0) {
            control(item.repeatMode == .track ? "repeat.1" : "repeat", "Repeat", tint: item.repeatMode == .off ? .secondary : .blue) { media.cycleRepeat() }
                .disabled(!item.isElected)
            Spacer()
            control("backward.fill", "Previous", size: 16) { media.previous() }.disabled(!item.supports(.previous))
            Spacer()
            control(item.isPlaying ? "pause.fill" : "play.fill", item.isControllable ? (item.isPlaying ? "Pause" : "Play") : "Open player", size: 22) { media.togglePlayPause() }
                .contentTransition(.symbolEffect(.replace))
            Spacer()
            control("forward.fill", "Next", size: 16) { media.next() }.disabled(!item.supports(.next))
            Spacer()
            control(item.isLiked ? "heart.fill" : "heart", "Favorite", tint: item.isLiked ? .pink : .secondary) { media.toggleLike() }
                .disabled(!media.canLike)
            Spacer()
            control("airplayaudio", "Audio output", tint: showsOutputs ? .blue : .secondary) { showsOutputs.toggle() }
        }
    }

    private func control(_ symbol: String, _ label: String, size: CGFloat = 13, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).foregroundStyle(tint).frame(width: 32, height: 30)
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: 10))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct LyricsStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).labelStyle(.titleAndIcon)
    }
}

/// The lyric line for the current position. Wakes only at upcoming line starts, and only while playing.
private struct LyricLineView: View {
    let lines: [LyricsService.LyricLine]
    let item: NowPlaying

    var body: some View {
        if item.isPlaying && item.timestamp != .distantPast {
            TimelineView(.explicit(upcomingDates)) { context in
                text(at: item.elapsed(at: context.date))
            }
        } else {
            text(at: item.elapsed(at: .now))
        }
    }

    /// Wall-clock moments at which the lines after the current position start.
    private var upcomingDates: [Date] {
        let rate = item.rate > 0 ? item.rate : 1
        let first = (LyricsService.lineIndex(in: lines, at: item.elapsed(at: .now)) ?? -1) + 1
        return lines[first...].map { item.timestamp.addingTimeInterval(($0.time - item.elapsed) / rate) }
    }

    private func text(at seconds: Double) -> some View {
        let line = LyricsService.lineIndex(in: lines, at: seconds).map { lines[$0].text } ?? ""
        return Text(line.isEmpty ? " " : line)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .contentTransition(.opacity)
            .animation(.easeInOut(duration: 0.35), value: line)
    }
}

struct ArtworkView: View {
    let image: CGImage?
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.1)
                    Image(systemName: "music.note").font(.system(size: size * 0.4)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

/// Ticks once per second, and only while something plays in an open panel.
struct SeekBar: View {
    let item: NowPlaying
    let onSeek: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        if item.isPlaying {
            TimelineView(.periodic(from: item.timestamp == .distantPast ? .now : item.timestamp, by: 1)) { bar(item.elapsed(at: $0.date)) }
        } else {
            bar(item.elapsed(at: .now))
        }
    }

    private func bar(_ elapsed: Double) -> some View {
        let shown = dragged ?? elapsed
        let fraction = item.duration > 0 ? shown / item.duration : 0
        let canSeek = item.duration > 0 && item.supports(.seek)
        return HStack(spacing: 8) {
            Text(Self.format(shown)).frame(width: 40, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule().fill(.white).frame(width: max(0, proxy.size.width * fraction))
                }
                .frame(height: dragged == nil ? 5 : 8)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { dragged = item.duration * min(1, max(0, $0.location.x / proxy.size.width)) }
                    .onEnded { _ in if let dragged { onSeek(dragged) }; dragged = nil }, isEnabled: canSeek)
                .animation(.easeOut(duration: 0.15), value: dragged == nil)
            }
            .frame(height: 16)
            Text(item.duration > 0 ? Self.format(item.duration) : "Live").frame(width: 40, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium).monospacedDigit())
        .foregroundStyle(.secondary)
        .accessibilityElement()
        .accessibilityLabel("Playback position")
        .accessibilityValue("\(Self.format(shown)) of \(Self.format(item.duration))")
        .accessibilityAdjustableAction { direction in
            guard canSeek else { return }
            onSeek(min(item.duration, max(0, elapsed + (direction == .increment ? 10 : -10))))
        }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(max(0, seconds)), hours = total / 3600
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}
