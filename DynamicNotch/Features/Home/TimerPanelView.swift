import SwiftUI

/// Presets, the wheels for any other length, the running countdown and the finished timer.
struct TimerPanelView: View {
    @Environment(AppServices.self) private var services
    @Binding var panel: HomePanel
    private var timer: TimerService { services.timer }

    var body: some View {
        ZStack {
            if timer.isFinished { finished.transition(IslandTransition()) }
            else if timer.isActive { running.transition(IslandTransition()) }
            else if panel == .customTimer { TimerPickerView(panel: $panel).transition(IslandTransition()) }
            else { presets.transition(IslandTransition()) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(NotchStateMachine.animation, value: panel)
        .animation(NotchStateMachine.animation, value: timer.isActive)
        .animation(NotchStateMachine.animation, value: timer.isFinished)
    }

    private var presets: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(WatchCircle.size), spacing: 8), count: 4), spacing: 8) {
            ForEach([1, 3, 5, 10, 15, 30, 60], id: \.self) { minutes in
                circle("\(minutes) minutes") { timer.start(seconds: Double(minutes) * 60) } label: {
                    VStack(spacing: -1) {
                        Text("\(minutes)").font(.system(size: 22, weight: .medium, design: .rounded)).foregroundStyle(.white)
                        Text("MIN").font(.system(size: 9, weight: .semibold, design: .rounded)).foregroundStyle(WatchCircle.orange)
                    }
                }
            }
            circle("Custom timer") { panel = .customTimer } label: {
                Image(systemName: "plus").font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
            }
        }
    }

    /// A button of the Apple Watch's Timers app: a gray disc with an orange ring just inside its edge.
    private func circle(_ name: String, action: @escaping () -> Void, @ViewBuilder label: () -> some View) -> some View {
        Button { Haptics.tap(services.settings); action() } label: {
            label()
                .frame(width: WatchCircle.size, height: WatchCircle.size)
                .background(WatchCircle.fill, in: .circle)
                .overlay { Circle().inset(by: WatchCircle.rim).strokeBorder(WatchCircle.orange, lineWidth: WatchCircle.ring) }
                .contentShape(.circle)
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: WatchCircle.size / 2))
        .accessibilityLabel(name)
        .help(name)
    }

    private var running: some View {
        VStack(spacing: 12) {
            Group {
                if let end = timer.endsAt, end > .now { Text(timerInterval: Date.now...end, countsDown: true) } else {
                    Text(SeekBar.format(timer.remainingWhenPaused ?? 0))
                }
            }
            .font(.system(size: 40, weight: .light).monospacedDigit())
            HStack {
                if timer.remainingWhenPaused == nil { button("Pause", .orange) { timer.pause() } } else { button("Resume", .green) { timer.resume() } }
                button("Cancel", .white.opacity(0.16)) { timer.cancel() }
            }
        }
    }

    private var finished: some View {
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                Text("Timer Done").font(.system(size: 22, weight: .semibold, design: .rounded)).foregroundStyle(.orange)
                Text(SeekBar.format(timer.duration)).font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                button("Repeat", .orange) { timer.restart() }
                button("Stop", .white.opacity(0.16)) { timer.cancel() }
            }
        }
    }

    private func button(_ title: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(title) { Haptics.tap(services.settings); action() }.buttonStyle(CapsuleButtonStyle(tint: tint))
    }
}

/// Measured from a watchOS screenshot, scaled to the notch.
private enum WatchCircle {
    static let size: CGFloat = 62, rim: CGFloat = 1.6, ring: CGFloat = 1.8
    static let orange = Color(red: 0.945, green: 0.639, blue: 0.329)
    static let fill = Color(red: 0.172, green: 0.168, blue: 0.166)
}

/// Hours, minutes and seconds on wheels, as in the Apple Watch's Timers app.
private struct TimerPickerView: View {
    @Environment(AppServices.self) private var services
    @Binding var panel: HomePanel
    @State private var time = TimerLength(seconds: 0)
    @State private var isLoaded = false

    var body: some View {
        VStack(spacing: 8) {
            if isLoaded {
                HStack(spacing: 6) {
                    NumberWheel(title: "HR", spokenUnit: "hours", count: 24, value: $time.hours)
                    colon
                    NumberWheel(title: "MIN", spokenUnit: "minutes", count: 60, value: $time.minutes)
                    colon
                    NumberWheel(title: "SEC", spokenUnit: "seconds", count: 60, value: $time.seconds)
                }
            }
            HStack {
                Button("Cancel") { Haptics.tap(services.settings); panel = .timer }.buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))
                Button("Start") {
                    Haptics.tap(services.settings)
                    services.settings.customTimer = time.total
                    services.timer.start(seconds: Double(time.total))
                    panel = .timer
                }
                .buttonStyle(CapsuleButtonStyle(tint: .green))
                .disabled(time.total == 0)
                .opacity(time.total == 0 ? 0.4 : 1)
            }
        }
        .onAppear { time = TimerLength(seconds: services.settings.customTimer); isLoaded = true }
    }

    private var colon: some View {
        Text(":").font(.system(size: 22, weight: .medium, design: .rounded)).foregroundStyle(.secondary).padding(.top, 10).accessibilityHidden(true)
    }
}

struct TimerLength: Equatable {
    var hours: Int, minutes: Int, seconds: Int
    var total: Int { hours * 3600 + minutes * 60 + seconds }

    init(seconds total: Int) {
        let total = min(max(0, total), 24 * 3600 - 1)
        (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
    }
}
