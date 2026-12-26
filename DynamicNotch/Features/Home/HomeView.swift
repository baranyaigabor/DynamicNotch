import SwiftUI

enum HomePanel { case main, outputs, timer, customTimer }

/// What is playing, with its lyrics and everything else that is going on beside it.
struct HomeView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var panel: HomePanel

    /// Without anything to show beside it the player has the whole width.
    private var hasCompanion: Bool { panel != .main || !services.ongoing.isEmpty || services.showsLyrics }
    /// Nothing playing, but live activities are running: let them take center stage.
    private var activitiesOnly: Bool { panel == .main && services.media.nowPlaying == nil && !services.ongoing.isEmpty }
    private var layoutAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.88)
    }

    var body: some View {
        Group {
            if activitiesOnly {
                HomeCompanionView(isFullWidth: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                HStack(spacing: 18) {
                    NowPlayingView(
                        showsOutputs: Binding(get: { panel == .outputs }, set: { panel = $0 ? .outputs : .main }),
                        showsLyrics: Binding(get: { panel == .main && services.settings.showsLyrics }, set: { services.settings.showsLyrics = $0; panel = .main }),
                        isWide: !hasCompanion
                    )
                    .frame(maxWidth: .infinity)
                    if hasCompanion {
                        Divider().overlay(.white.opacity(0.1))
                            .transition(.opacity)
                        Group {
                            switch panel {
                            case .main: HomeCompanionView().transition(IslandTransition())
                            case .outputs: AirPlayPickerView().transition(IslandTransition())
                            case .timer, .customTimer: TimerPanelView(panel: $panel).transition(IslandTransition())
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .trailing)))
                    }
                }
            }
        }
        .animation(layoutAnimation, value: hasCompanion)
        .animation(layoutAnimation, value: panel)
        .animation(layoutAnimation, value: activitiesOnly)
    }
}
