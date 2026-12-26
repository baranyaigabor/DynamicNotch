import SwiftUI

enum HomePanel { case calendar, outputs, timer, customTimer }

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
                case .timer, .customTimer: TimerPanelView(panel: $panel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }
}
