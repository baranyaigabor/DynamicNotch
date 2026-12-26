import SwiftUI

/// Left and right wings of the compact island, with the camera gap in between.
struct CompactPillView: View {
    @Environment(AppServices.self) private var services
    let activity: Activity
    let cameraWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ActivityLeading(activity: activity).frame(maxWidth: .infinity)
            Color.clear.frame(width: cameraWidth)
            ActivityTrailing(activity: activity).frame(maxWidth: .infinity)
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .accessibilityElement(children: .combine)
    }
}

/// The detached circle showing the second activity.
struct SplitBubbleView: View {
    let activity: Activity
    let size: CGFloat

    var body: some View {
        if activity.kind == .recording { ScreenSharingPill() } else {
            Group { if activity.kind == .muted { MicMuteLeading(showsName: false) } else { ActivityLeading(activity: activity) } }
                .font(.system(size: 12, weight: .semibold))
                .frame(width: size, height: size)
                .background(.black, in: .circle)
                .overlay { if let progress = activity.progress { ProgressRing(progress: progress).padding(2) } }
        }
    }
}

/// Green for the camera, orange for the microphone, as on the iPhone.
struct PrivacyDot: View {
    let kind: Activity.Kind

    var body: some View {
        Circle()
            .fill(kind == .camera ? .green : .orange)
            .frame(width: NotchGeometry.dotSize, height: NotchGeometry.dotSize)
            .accessibilityElement()
            .accessibilityLabel(kind == .camera ? "Camera in use" : "Microphone in use")
    }
}

/// The same button macOS puts in the menu bar while an app sees the screen.
struct ScreenSharingPill: View {
    nonisolated static let size = CGSize(width: 40, height: 23)

    var body: some View {
        Image(systemName: "rectangle.inset.filled.and.person.filled")
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: Self.size.width, height: Self.size.height)
            .background(.indigo, in: .capsule)
            .accessibilityElement()
            .accessibilityLabel("An app can see the screen")
            .help("An app can see the screen")
    }
}

private struct ActivityLeading: View {
    @Environment(AppServices.self) private var services
    let activity: Activity

    var body: some View {
        switch activity.kind {
        case .media: ArtworkView(image: services.media.artwork, size: 22, radius: 6)
        case .recording: ScreenSharingPill()
        case .camera, .microphone: PrivacyDot(kind: activity.kind)
        case .muted: MicMuteLeading()
        case .agent: Image(symbol: AppSymbol.agent).foregroundStyle(.purple).accessibilityLabel("Agent working")
        case .timer: Image(systemName: activity.isRinging ? "bell.fill" : activity.isPaused ? "pause.fill" : "timer").foregroundStyle(.orange).accessibilityLabel("Timer")
        case .download: Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue).accessibilityLabel("Downloading \(activity.title)")
        case .meeting: Label(activity.title, systemImage: "video.fill").foregroundStyle(.green).lineLimit(1).padding(.horizontal, 8)
        case .bridged: Label(activity.title, systemImage: "iphone").lineLimit(1).padding(.horizontal, 8)
        }
    }
}

private struct ActivityTrailing: View {
    @Environment(AppServices.self) private var services
    let activity: Activity

    var body: some View {
        switch activity.kind {
        case .media:
            WaveformView(isPlaying: !activity.isPaused && !services.power.isSuspended, isLowPower: services.power.isLowPower)
                .frame(width: 21, height: 16)
                .accessibilityHidden(true)
        case .camera, .microphone: EmptyView()
        case .muted: MicMuteTrailing()
        case .recording, .agent:
            if let start = activity.startedAt { Text(start, style: .timer).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        case .timer:
            if activity.isRinging {
                Button("Stop") { Haptics.tap(services.settings); services.timer.cancel() }.buttonStyle(CapsuleButtonStyle(tint: .orange))
            } else if let end = activity.endsAt, end > .now { countdown(to: end).foregroundStyle(.orange) } else { Text(activity.title).foregroundStyle(.orange) }
        case .download:
            if let progress = activity.progress { Text(progress, format: .percent.precision(.fractionLength(0))) } else {
                Text("…").foregroundStyle(.secondary)
            }
        case .meeting:
            HStack(spacing: 6) {
                if let end = activity.endsAt, end > .now { countdown(to: end) } else { Text("Now") }
                if let url = activity.url {
                    Button("Join") { NSWorkspace.shared.open(url) }.buttonStyle(CapsuleButtonStyle(tint: .green))
                }
            }
        case .bridged:
            Button("Open") { services.bridge.press() }.buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.2)))
        }
    }

    private func countdown(to end: Date) -> some View {
        Text(timerInterval: Date.now...end, countsDown: true).multilineTextAlignment(.center)
    }
}

private struct ProgressRing: View {
    let progress: Double

    var body: some View {
        Circle().trim(from: 0, to: progress)
            .stroke(.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}
