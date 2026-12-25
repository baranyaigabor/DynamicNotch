import SwiftUI

enum HomePanel { case calendar, outputs, timer }

struct HomeView: View {
    @Binding var panel: HomePanel

    var body: some View {
        HStack(spacing: 18) {
            NowPlayingView(showsOutputs: Binding(get: { panel == .outputs }, set: { panel = $0 ? .outputs : .calendar }))
                .frame(maxWidth: .infinity)
            Divider().overlay(.white.opacity(0.1))
            Group {
                switch panel {
                case .calendar: CalendarPreviewView()
                case .outputs: AirPlayPickerView()
                case .timer: TimerPanelView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}

private struct TimerPanelView: View {
    @Environment(AppServices.self) private var services
    private var timer: TimerService { services.timer }

    var body: some View {
        VStack(spacing: 12) {
            if timer.isActive {
                Group {
                    if let end = timer.endsAt, end > .now { Text(timerInterval: Date.now...end, countsDown: true) } else {
                        Text(SeekBar.format(timer.remainingWhenPaused ?? 0))
                    }
                }
                .font(.system(size: 40, weight: .light).monospacedDigit())
                HStack {
                    if timer.remainingWhenPaused == nil {
                        Button("Pause") { timer.pause() }.buttonStyle(CapsuleButtonStyle(tint: .orange))
                    } else {
                        Button("Resume") { timer.resume() }.buttonStyle(CapsuleButtonStyle(tint: .green))
                    }
                    Button("Cancel") { timer.cancel() }.buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))
                }
            } else {
                Text("Start a timer").font(.system(size: 13, weight: .semibold))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach([1, 5, 10, 15, 25, 50], id: \.self) { minutes in
                        Button { timer.start(minutes: Double(minutes)) } label: {
                            Text("\(minutes) min").font(.system(size: 12, weight: .medium)).frame(maxWidth: .infinity).frame(height: 34)
                                .background(.white.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(IslandButtonStyle(cornerRadius: 10))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
