import SwiftUI

/// Lyrics that follow the song, as in Apple Music.
/// Wakes only when a line starts or a dot fills up, and only while playing.
struct LyricsView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: NowPlaying

    @State private var isBrowsing = false
    @State private var resumeTask: Task<Void, Never>?
    @State private var hoveredIndex: Int?
    @State private var lead = 0.0

    /// A line takes a moment to light up, so it starts early and is white when it is sung.
    /// Headphones play later than the player says, which takes some of that back.
    private static let glide = 0.2

    private static let introGapThreshold: Double = 4
    private static let introID = -1
    private static let followAnchor = UnitPoint(x: 0.5, y: 0.42)

    var body: some View {
        Group {
            switch services.lyrics.state {
            case .synced(let lines):
                LyricsClock(item: item, moments: moments(of: lines), lead: lead) { syncedList(lines: lines, elapsed: $0) }
            case .plain(let text):
                plainView(text)
            case .off, .loading, .unavailable:
                EmptyView()
            }
        }
        .task(id: item.title) { lead = Self.glide - AudioProperty.outputLatency }
        .onDisappear {
            resumeTask?.cancel()
            resumeTask = nil
        }
    }

    // MARK: Synced

    private func syncedList(lines: [LyricsService.LyricLine], elapsed: Double) -> some View {
        let activeIndex = LyricsService.lineIndex(in: lines, at: elapsed)
        let hasIntro = (lines.first?.time ?? 0) >= Self.introGapThreshold
        let targetID = activeIndex ?? (hasIntro ? Self.introID : 0)
        let canSeek = item.supports(.seek)
        let isDuet = lines.contains(where: \.isSecond)

        return ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    if hasIntro {
                        let introActive = activeIndex == nil
                        let progress = introActive ? min(1, max(0, elapsed / max(lines[0].time, 0.1))) : 1
                        if introActive {
                            InstrumentalDots(progress: progress, reduceMotion: reduceMotion)
                                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                                .id(Self.introID)
                        }
                    }

                    ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                        let isActive = index == activeIndex
                        let distance = activeIndex.map { abs(index - $0) } ?? (index + 1)
                        let isBlank = line.text.trimmingCharacters(in: .whitespaces).isEmpty

                        if isBlank {
                            if isActive {
                                let end = lines.indices.contains(index + 1) ? lines[index + 1].time : max(item.duration, line.time + 4)
                                let progress = min(1, max(0, (elapsed - line.time) / max(end - line.time, 0.1)))
                                InstrumentalDots(progress: progress, reduceMotion: reduceMotion)
                                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                                    .id(index)
                                    .transition(.opacity)
                            } else {
                                Color.clear
                                    .frame(height: 6)
                                    .id(index)
                            }
                        } else {
                            lyricRow(line: line, index: index, isActive: isActive, distance: distance, canSeek: canSeek, isDuet: isDuet)
                                .id(index)
                        }
                    }
                }
                .padding(.top, 14)
                .padding(.bottom, 48)
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.never)
            .mask { fadeMask }
            .onAppear {
                proxy.scrollTo(targetID, anchor: Self.followAnchor)
            }
            .onChange(of: targetID) { _, newTarget in
                guard !isBrowsing else { return }
                scroll(proxy, to: newTarget)
            }
            .onChange(of: isBrowsing) { _, browsing in
                if !browsing { scroll(proxy, to: targetID) }
            }
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .interacting, .tracking, .decelerating:
                    resumeTask?.cancel()
                    if !isBrowsing { isBrowsing = true }
                case .idle:
                    if isBrowsing { scheduleResume() }
                case .animating:
                    break
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Synced lyrics")
    }

    private func lyricRow(line: LyricsService.LyricLine, index: Int, isActive: Bool, distance: Int, canSeek: Bool, isDuet: Bool) -> some View {
        let isHovered = hoveredIndex == index && canSeek
        let opacity = lineOpacity(isActive: isActive, distance: distance, isHovered: isHovered)
        let blur = lineBlur(isActive: isActive, distance: distance)
        let scale: CGFloat = isActive || isBrowsing ? 1.0 : 0.95

        return Button {
            guard canSeek else { return }
            Haptics.tap(services.settings)
            resumeTask?.cancel()
            isBrowsing = false
            services.media.seek(to: line.time)
        } label: {
            Text(line.text)
                .font(.system(size: 15.5, weight: .bold))
                .foregroundStyle(.white.opacity(opacity))
                .multilineTextAlignment(line.isSecond ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
                // Two singers leave each other some room, or long lines would fill both sides.
                .padding(line.isSecond ? .leading : .trailing, isDuet ? 44 : 0)
                .frame(maxWidth: .infinity, minHeight: 24, alignment: line.isSecond ? .trailing : .leading)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(.white.opacity(isHovered ? 0.08 : 0), in: .rect(cornerRadius: 7, style: .continuous))
                .scaleEffect(scale, anchor: line.isSecond ? .trailing : .leading)
                .blur(radius: blur)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering in hoveredIndex = hovering ? index : (hoveredIndex == index ? nil : hoveredIndex) }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.86), value: isActive)
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .easeOut(duration: 0.22), value: isBrowsing)
        .accessibilityLabel(line.text)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityHint(canSeek ? "Double-click to jump to this line" : "")
    }

    private func lineOpacity(isActive: Bool, distance: Int, isHovered: Bool) -> Double {
        if isActive { return 1.0 }
        if isHovered { return 0.88 }
        if isBrowsing { return 0.7 }
        switch distance {
        case 1: return 0.42
        case 2: return 0.26
        default: return 0.16
        }
    }

    private func lineBlur(isActive: Bool, distance: Int) -> CGFloat {
        guard !reduceMotion, !isActive, !isBrowsing else { return 0 }
        switch distance {
        case 1: return 0.55
        case 2: return 1.2
        // Further away nothing is visible, and a blur costs the same there.
        case 3...5: return 1.9
        default: return 0
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, to target: Int) {
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.46, dampingFraction: 0.86)) {
            proxy.scrollTo(target, anchor: Self.followAnchor)
        }
    }

    private func scheduleResume() {
        resumeTask?.cancel()
        resumeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            isBrowsing = false
        }
    }

    /// When lines start, and the two steps at which the dots of a gap fill up.
    private func moments(of lines: [LyricsService.LyricLine]) -> [Double] {
        var gaps: [(start: Double, end: Double)] = []
        if let first = lines.first?.time, first >= Self.introGapThreshold { gaps.append((0, first)) }
        for (index, line) in lines.enumerated() where line.text.trimmingCharacters(in: .whitespaces).isEmpty {
            gaps.append((line.time, lines.indices.contains(index + 1) ? lines[index + 1].time : max(item.duration, line.time + 4)))
        }
        let steps = gaps.flatMap { gap in [1.0, 2.0].map { gap.start + (gap.end - gap.start) * $0 / 3 } }
        return (lines.map(\.time) + steps).sorted()
    }

    // MARK: Plain

    private func plainView(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "text.alignleft")
                    .font(.system(size: 9, weight: .semibold))
                Text("Not synced")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 4)

            ScrollView(.vertical) {
                Text(text)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineSpacing(5)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    .padding(.bottom, 22)
                    .padding(.horizontal, 4)
            }
            .scrollIndicators(.never)
            .mask { plainFadeMask }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Lyrics, not synced")
    }

    private var fadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.08),
                .init(color: .black, location: 0.84),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var plainFadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.05),
                .init(color: .black, location: 0.86),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Apple Music's three instrumental dots that fill across a gap.
private struct InstrumentalDots: View {
    let progress: Double
    let reduceMotion: Bool

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<3, id: \.self) { index in
                let active = progress >= Double(index) / 3.0
                Circle()
                    .fill(.white.opacity(active ? 0.94 : 0.24))
                    .frame(width: 7.5, height: 7.5)
                    .scaleEffect(active ? 1.0 : 0.78)
                    .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.8), value: active)
            }
        }
        .padding(.leading, 4)
        .accessibilityElement()
        .accessibilityLabel("Instrumental break")
    }
}
