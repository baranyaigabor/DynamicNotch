import SwiftUI

/// The right half of Home (or the full width when nothing is playing):
/// ongoing live activities and the lyrics of what is playing.
struct HomeCompanionView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True when nothing is playing and activities are the main thing on Home.
    var isFullWidth = false

    @State private var expandsActivities = false

    var body: some View {
        Group {
            if let item = services.media.nowPlaying, services.showsLyrics {
                lyricsAndActivities(item: item)
            } else {
                activitiesOnly
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.36, dampingFraction: 0.86), value: expandsActivities)
        // Rows come and go with a timer or a download, and the lyrics make room.
        .animation(reduceMotion ? .easeOut(duration: 0.16) : .spring(response: 0.42, dampingFraction: 0.86), value: services.ongoing.map(\.id))
        .onChange(of: services.ongoing.count) { _, count in
            if count <= 1 { expandsActivities = false }
        }
    }

    @ViewBuilder
    private func lyricsAndActivities(item: NowPlaying) -> some View {
        if services.ongoing.count <= 1 {
            VStack(spacing: 6) {
                if let only = services.ongoing.first { OngoingRow(activity: only, style: .compact).transition(OngoingRow.arrival) }
                LyricsView(item: item)
            }
        } else {
            VStack(spacing: 6) {
                CompactActivitiesStrip(
                    activities: services.ongoing,
                    isExpanded: $expandsActivities
                )
                if expandsActivities {
                    ScrollView(.vertical) {
                        VStack(spacing: 5) {
                            ForEach(services.ongoing) { OngoingRow(activity: $0, style: .compact).transition(OngoingRow.arrival) }
                        }
                        .padding(.bottom, 2)
                    }
                    .scrollIndicators(.never)
                    .transition(.opacity)
                } else {
                    LyricsView(item: item)
                        .transition(.opacity)
                }
            }
        }
    }

    @ViewBuilder
    private var activitiesOnly: some View {
        if services.ongoing.count == 1, let only = services.ongoing.first {
            VStack {
                Spacer(minLength: 0)
                OngoingRow(activity: only, style: isFullWidth ? .heroWide : .hero).transition(OngoingRow.arrival)
                Spacer(minLength: 0)
            }
        } else if isFullWidth {
            let grid = LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 9) {
                ForEach(services.ongoing) { OngoingRow(activity: $0, style: .wideCard) }
            }
            if services.ongoing.count <= 4 {
                grid
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical) {
                    grid.padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .mask { scrollBottomFade }
            }
        } else {
            ScrollView(.vertical) {
                VStack(spacing: 6) {
                    ForEach(services.ongoing) { OngoingRow(activity: $0, style: .card).transition(OngoingRow.arrival) }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.never)
            .mask {
                if services.ongoing.count > 3 {
                    scrollBottomFade
                } else {
                    Color.black
                }
            }
        }
    }

    private var scrollBottomFade: some View {
        LinearGradient(
            stops: [
                .init(color: .black, location: 0),
                .init(color: .black, location: 0.84),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// One compact bar above lyrics when two or more activities are running.
/// Shows the highest-priority activity and a pill with the remaining icons to expand them all.
private struct CompactActivitiesStrip: View {
    @Environment(AppServices.self) private var services
    let activities: [Activity]
    @Binding var isExpanded: Bool

    var body: some View {
        let primary = activities[0]
        let rest = Array(activities.dropFirst())
        let accent = OngoingStyle.accent(for: primary, audibleDevice: services.microphone.audibleDevice)

        HStack(spacing: 6) {
            OngoingIcon(activity: primary, size: 11)
                .foregroundStyle(accent)
                .frame(width: 22, height: 22)
                .background(accent.opacity(0.18), in: .circle)

            Text(OngoingStyle.title(for: primary, audibleDevice: services.microphone.audibleDevice))
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)

            OngoingLiveValue(activity: primary, compact: true)
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent)
                .fixedSize()
                .layoutPriority(1)

            Spacer(minLength: 2)

            OngoingPrimaryAction(activity: primary, singleAction: true)
                .layoutPriority(1)

            Button {
                Haptics.tap(services.settings)
                isExpanded.toggle()
            } label: {
                HStack(spacing: 3) {
                    if isExpanded {
                        Image(systemName: "quote.bubble.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                    } else {
                        ForEach(rest.prefix(3)) { item in
                            OngoingIcon(activity: item, size: 9)
                                .foregroundStyle(OngoingStyle.accent(for: item, audibleDevice: services.microphone.audibleDevice))
                        }
                        if rest.count > 3 {
                            Text("+\(rest.count - 3)")
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 7)
                .frame(minWidth: 26, minHeight: 24)
                .background(.white.opacity(isExpanded ? 0.2 : 0.1), in: .capsule)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Show lyrics" : "Show all \(activities.count) live activities")
            .help(isExpanded ? "Show lyrics" : "Show all \(activities.count) live activities")
        }
        .padding(.leading, 6)
        .padding(.trailing, 5)
        .frame(height: 32)
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
        }
    }
}

struct OngoingRow: View {
    enum Style { case compact, card, wideCard, hero, heroWide }
    static let arrival = AnyTransition.scale(scale: 0.9, anchor: .top).combined(with: .opacity)

    @Environment(AppServices.self) private var services
    let activity: Activity
    var style: Style = .card

    private var accent: Color { OngoingStyle.accent(for: activity, audibleDevice: services.microphone.audibleDevice) }
    private var title: String { OngoingStyle.title(for: activity, audibleDevice: services.microphone.audibleDevice) }

    var body: some View {
        switch style {
        case .hero, .heroWide:
            heroLayout
        case .compact, .card, .wideCard:
            rowLayout
        }
    }

    private var rowLayout: some View {
        let isCompact = style == .compact
        let isWide = style == .wideCard
        let iconBox: CGFloat = isCompact ? 24 : isWide ? 32 : 28
        let corner: CGFloat = isCompact ? 10 : isWide ? 14 : 12

        return HStack(spacing: isWide ? 10 : 8) {
            OngoingIcon(activity: activity, size: isCompact ? 11.5 : isWide ? 14 : 13)
                .foregroundStyle(accent)
                .frame(width: iconBox, height: iconBox)
                .background(accent.opacity(0.18), in: .circle)

            VStack(alignment: .leading, spacing: activity.kind == .download && activity.progress != nil ? 5 : 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: isCompact ? 11.5 : isWide ? 13 : 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if activity.kind == .download {
                        Spacer(minLength: 2)
                        liveValueView(size: isCompact ? 11 : 12)
                    }
                }
                if activity.kind == .download, let progress = activity.progress {
                    ProgressBar(progress: progress, tint: accent)
                } else {
                    liveValueView(size: isCompact ? 10.5 : isWide ? 12 : 11.5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            OngoingPrimaryAction(activity: activity, singleAction: false)
        }
        .padding(.horizontal, isCompact ? 8 : isWide ? 12 : 10)
        .padding(.vertical, isCompact ? 6 : isWide ? 9 : 7)
        .frame(minHeight: isCompact ? 36 : isWide ? 52 : 42)
        .background(.white.opacity(0.075), in: .rect(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(accent.opacity(activity.isRinging ? 0.55 : 0.12), lineWidth: activity.isRinging ? 1 : 0.5)
        }
        .accessibilityElement(children: .contain)
    }

    private var heroLayout: some View {
        let wide = style == .heroWide
        return HStack(spacing: wide ? 16 : 12) {
            OngoingIcon(activity: activity, size: wide ? 20 : 18)
                .foregroundStyle(accent)
                .frame(width: wide ? 46 : 40, height: wide ? 46 : 40)
                .background(accent.opacity(0.18), in: .circle)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: wide ? 14 : 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                liveValueView(size: wide ? 26 : 22, weight: .medium)

                if activity.kind == .download, let progress = activity.progress {
                    ProgressBar(progress: progress, tint: accent)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            OngoingPrimaryAction(activity: activity, singleAction: false)
        }
        .padding(.horizontal, wide ? 18 : 14)
        .padding(.vertical, wide ? 14 : 12)
        .background(.white.opacity(0.075), in: .rect(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accent.opacity(activity.isRinging ? 0.6 : 0.14), lineWidth: activity.isRinging ? 1 : 0.5)
        }
        .frame(maxWidth: wide ? 480 : .infinity)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func liveValueView(size: CGFloat, weight: Font.Weight = .medium) -> some View {
        OngoingLiveValue(activity: activity, compact: false)
            .font(.system(size: size, weight: weight).monospacedDigit())
            .foregroundStyle(activity.kind == .timer || activity.kind == .meeting ? accent : .secondary)
    }
}

private struct OngoingIcon: View {
    @Environment(AppServices.self) private var services
    let activity: Activity
    let size: CGFloat

    var body: some View {
        Group {
            switch activity.kind {
            case .agent:
                Image(symbol: AppSymbol.agent)
            case .muted:
                if services.microphone.audibleDevice != nil { Image(systemName: "exclamationmark.triangle.fill") } else {
                    MicGlyph(isMuted: true, background: Color(red: 0.24, green: 0.065, blue: 0.055), drawsOnAppear: true)
                }
            case .timer:
                Image(systemName: activity.isRinging ? "bell.fill" : activity.isPaused ? "pause.fill" : "timer")
            case .meeting:
                Image(systemName: "video.fill")
            case .download:
                Image(systemName: "arrow.down.circle.fill")
            case .recording:
                Image(systemName: "rectangle.inset.filled.and.person.filled")
            case .bridged:
                Image(systemName: "iphone")
            case .camera:
                Image(systemName: "video.fill")
            case .microphone:
                Image(systemName: "mic.fill")
            case .media:
                Image(systemName: "music.note")
            }
        }
        .font(.system(size: size, weight: .semibold))
    }
}

private struct OngoingLiveValue: View {
    @Environment(AppServices.self) private var services
    let activity: Activity
    let compact: Bool

    var body: some View {
        switch activity.kind {
        case .timer:
            if activity.isRinging {
                Text(services.timer.duration > 0 ? SeekBar.format(services.timer.duration) : "Done")
            } else if activity.isPaused {
                let remaining = services.timer.remainingWhenPaused ?? 0
                Text(remaining > 0 ? SeekBar.format(remaining) : "Paused")
            } else if let end = activity.endsAt, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true)
            } else {
                Text("0:00")
            }
        case .meeting:
            if let end = activity.endsAt, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true)
            } else {
                Text("Now")
            }
        case .muted:
            if !compact {
                Text(services.microphone.audibleDevice != nil ? "Mute in call or switch mic" : "All microphones muted")
                    .lineLimit(1)
            }
        case .agent, .recording:
            if let start = activity.startedAt {
                Text(start, style: .timer)
            }
        case .download:
            if let progress = activity.progress {
                Text(progress, format: .percent.precision(.fractionLength(0)))
            } else {
                Text("…")
            }
        case .bridged, .camera, .microphone, .media:
            EmptyView()
        }
    }
}

private struct OngoingPrimaryAction: View {
    @Environment(AppServices.self) private var services
    let activity: Activity
    /// Only one compact button in the multi-activity strip; full rows show pause and cancel.
    let singleAction: Bool

    var body: some View {
        switch activity.kind {
        case .timer:
            if activity.isRinging {
                Button("Stop") {
                    Haptics.tap(services.settings)
                    services.timer.cancel()
                }
                .buttonStyle(CapsuleButtonStyle(tint: .orange))
                .frame(minHeight: 24)
                .accessibilityLabel("Stop timer")
            } else {
                let isPaused = activity.isPaused || services.timer.remainingWhenPaused != nil
                HStack(spacing: 5) {
                    circleAction(
                        symbol: isPaused ? "play.fill" : "pause.fill",
                        label: isPaused ? "Resume timer" : "Pause timer",
                        tint: isPaused ? .green : .orange,
                        fill: (isPaused ? Color.green : .orange).opacity(0.22)
                    ) {
                        isPaused ? services.timer.resume() : services.timer.pause()
                    }
                    if !singleAction {
                        circleAction(
                            symbol: "xmark",
                            label: "Cancel timer",
                            tint: .white.opacity(0.8),
                            fill: .white.opacity(0.12)
                        ) {
                            services.timer.cancel()
                        }
                    }
                }
            }
        case .meeting:
            if let url = activity.url {
                Button("Join") {
                    Haptics.tap(services.settings)
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(CapsuleButtonStyle(tint: .green))
                .frame(minHeight: 24)
                .accessibilityLabel("Join \(activity.title)")
            }
        case .muted:
            Button("Unmute") {
                Haptics.tap(services.settings)
                services.microphone.toggle()
            }
            .buttonStyle(CapsuleButtonStyle(tint: .red))
            .frame(minHeight: 24)
            .accessibilityLabel("Unmute all microphones")
        case .bridged:
            Button("Open") {
                Haptics.tap(services.settings)
                services.bridge.press()
            }
            .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.2)))
            .frame(minHeight: 24)
            .accessibilityLabel("Open \(activity.title)")
        case .agent, .download, .recording, .camera, .microphone, .media:
            EmptyView()
        }
    }

    private func circleAction(symbol: String, label: String, tint: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap(services.settings)
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(fill, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: 12))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct ProgressBar: View {
    let progress: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.14))
                Capsule().fill(tint).frame(width: max(0, proxy.size.width * min(1, max(0, progress))))
            }
        }
        .frame(height: 3.5)
        .accessibilityHidden(true)
    }
}

private enum OngoingStyle {
    static func accent(for activity: Activity, audibleDevice: String?) -> Color {
        switch activity.kind {
        case .timer: .orange
        case .meeting: .green
        case .muted: audibleDevice != nil ? MicMuteStyle.warning : .red
        case .agent: .purple
        case .download: .blue
        case .recording: .indigo
        case .camera: .green
        case .microphone: .orange
        case .media, .bridged: .white
        }
    }

    static func title(for activity: Activity, audibleDevice: String?) -> String {
        switch activity.kind {
        case .timer:
            activity.isRinging ? "Timer Done" : (activity.title.isEmpty ? "Timer" : activity.title)
        case .muted:
            if let device = audibleDevice { "\(MicMuteStyle.shortName(device)) still heard" } else { "Muted" }
        case .agent:
            activity.title.isEmpty ? "Agent working" : activity.title
        case .download:
            activity.title.isEmpty ? "Download" : activity.title
        case .meeting:
            activity.title.isEmpty ? "Meeting" : activity.title
        case .recording:
            activity.title.isEmpty ? "Screen sharing" : activity.title
        case .bridged:
            activity.title.isEmpty ? "Activity" : activity.title
        case .camera:
            "Camera"
        case .microphone:
            "Microphone"
        case .media:
            activity.title
        }
    }
}
