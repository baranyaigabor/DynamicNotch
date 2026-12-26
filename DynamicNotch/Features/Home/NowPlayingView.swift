import SwiftUI

struct NowPlayingView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var showsOutputs: Bool
    @Binding var showsLyrics: Bool
    /// Nothing beside it, so it has the whole width of the notch.
    var isWide = false

    private var media: MediaRemoteService { services.media }
    private var transitionAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.88)
    }

    var body: some View {
        content
            .animation(transitionAnimation, value: isWide)
            .animation(transitionAnimation, value: services.lyrics.hasText)
            .onAppear(perform: updateLyrics)
            .onChange(of: media.nowPlaying) { _, _ in updateLyrics() }
            .onChange(of: services.settings.onlineLyrics) { _, _ in updateLyrics() }
    }

    @ViewBuilder private var content: some View {
        if let item = media.nowPlaying {
            PlayerLayout(isWide: isWide) {
                artwork(size: isWide ? PlayerLayout.wideArtwork : PlayerLayout.artwork)
                trackInfo(item)
                SeekBar(item: item) { media.seek(to: $0) }
                controls(item)
            }
        } else {
            emptyState
        }
    }

    private func trackInfo(_ item: NowPlaying) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
            if !item.artist.isEmpty {
                Text(item.artist)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if services.settings.onlineLyrics, services.lyrics.state == .unavailable, LyricsService.isMusicPlayer(item.bundleID) {
                Label("No lyrics", systemImage: "quote.bubble")
                    .font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).labelStyle(.titleAndIcon)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "music.note")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 44, height: 44)
                .background(.white.opacity(0.06), in: .rect(cornerRadius: 12, style: .continuous))
            Text(services.settings.media ? "Nothing playing" : "Now Playing is off")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func artwork(size: CGFloat) -> some View {
        let radius = size * 0.155
        return Button {
            Haptics.tap(services.settings)
            media.openSource()
        } label: {
            ArtworkView(image: media.artwork, size: size, radius: radius)
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(.white.opacity(0.1), lineWidth: 0.5)
                }
                .overlay(alignment: .bottomTrailing) {
                    if let icon = media.sourceIcon {
                        Image(nsImage: icon).resizable().frame(width: 26, height: 26).offset(x: 6, y: 6)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open player")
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
            if services.lyrics.hasText {
                control(showsLyrics ? "quote.bubble.fill" : "quote.bubble", showsLyrics ? "Hide lyrics" : "Show lyrics", tint: showsLyrics ? .white : .secondary) { showsLyrics.toggle() }
                    .contentTransition(.symbolEffect(.replace))
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                Spacer()
            }
            control("airplayaudio", "Audio output", tint: showsOutputs ? .blue : .secondary) { showsOutputs.toggle() }
        }
    }

    private func control(_ symbol: String, _ label: String, size: CGFloat = 13, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap(services.settings)
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: size, weight: .medium)).foregroundStyle(tint).frame(width: 32, height: 30)
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: 10))
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Cover, text, seek bar and controls, in two arrangements. One layout instead of two views, so that
/// each part glides to its new place and nothing is there twice on the way.
private struct PlayerLayout: Layout {
    static let artwork: CGFloat = 76, wideArtwork: CGFloat = 108
    private static let bar: CGFloat = 16, buttons: CGFloat = 30
    let isWide: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 306, height: 138))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 4 else { return }
        func place(_ index: Int, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
            subviews[index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: width, height: height))
        }
        if isWide {
            let cover = Self.wideArtwork, x = bounds.minX + 6 + cover + 20, width = bounds.maxX - 6 - x
            let text = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            let top = bounds.midY - (text + 10 + Self.bar + 10 + Self.buttons) / 2
            place(0, bounds.minX + 6, bounds.midY - cover / 2, cover, cover)
            place(1, x, top, width, text)
            place(2, x, top + text + 10, width, Self.bar)
            place(3, x, top + text + 20 + Self.bar, width, Self.buttons)
        } else {
            let cover = Self.artwork, x = bounds.minX + cover + 12, width = bounds.maxX - x
            let text = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            let top = bounds.midY - (cover + 8 + Self.bar + 8 + Self.buttons) / 2
            place(0, bounds.minX, top, cover, cover)
            place(1, x, top + (cover - text) / 2, width, text)
            place(2, bounds.minX, top + cover + 8, bounds.width, Self.bar)
            place(3, bounds.minX, top + cover + 16 + Self.bar, bounds.width, Self.buttons)
        }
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
