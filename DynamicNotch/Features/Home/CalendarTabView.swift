import SwiftUI

/// The calendar with the whole width of the notch.
struct CalendarTabView: View {
    /// Below the header. Sideways swipes turn the days here and switch tabs everywhere below.
    static let stripHeight: CGFloat = 52

    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var calendar: CalendarService { services.calendar }

    var body: some View {
        content
            .onDisappear { calendar.returnToToday() }
    }

    @ViewBuilder private var content: some View {
        if !services.settings.calendar {
            message("calendar", "Calendar is off")
        } else if !calendar.isAuthorized {
            VStack(spacing: 10) {
                message("calendar.badge.exclamationmark", "See your events here")
                Button("Allow Calendar Access") {
                    Haptics.tap(services.settings)
                    Task { await calendar.requestAccess() }
                }
                .buttonStyle(CapsuleButtonStyle(tint: .blue))
                .frame(minHeight: 26)
            }
            .padding(.bottom, 10)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    monthLabel
                    DayWheel(day: Bindable(calendar).selectedDay, today: calendar.today, visibleDays: 13)
                    // Always there and only hidden: if the wheel changed its width, every day would move under the pointer.
                    let isAway = calendar.selectedDay != calendar.today
                    Button("Today") {
                        Haptics.tap(services.settings)
                        calendar.returnToToday()
                    }
                    .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))
                    .frame(minHeight: 24)
                    .opacity(isAway ? 1 : 0)
                    .disabled(!isAway)
                    .accessibilityHidden(!isAway)
                    .accessibilityLabel("Return to today")
                }
                .animation(reduceMotion ? .easeOut(duration: 0.16) : .smooth(duration: 0.22), value: calendar.selectedDay == calendar.today)

                Divider().overlay(.white.opacity(0.08))

                eventGrid
                    .id(calendar.loadedDay)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            }
            .animation(reduceMotion ? .easeOut(duration: 0.16) : .smooth(duration: 0.22), value: calendar.loadedDay)
        }
    }

    private var monthLabel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(calendar.selectedDay, format: .dateTime.month(.abbreviated))
                .font(.system(size: 16, weight: .bold))
                .contentTransition(.numericText())
            Text(calendar.selectedDay, format: .dateTime.year())
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: calendar.selectedDay)
        // Fixed width keeps the wheel from shifting when a wider month name appears.
        .frame(width: 42, alignment: .leading)
    }

    @ViewBuilder private var eventGrid: some View {
        if calendar.events.isEmpty {
            message("checkmark.circle", "No events")
        } else {
            ScrollView(.vertical) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 7) {
                    ForEach(calendar.events) { event in
                        CalendarEventCard(event: event)
                    }
                }
                .padding(.top, 2)
                .padding(.bottom, 2)
            }
            .scrollIndicators(.never)
            .mask {
                if calendar.events.count > 4 {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.84),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                } else {
                    Color.black
                }
            }
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20))
                .foregroundStyle(.tertiary)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CalendarEventCard: View {
    @Environment(AppServices.self) private var services
    let event: CalendarEvent

    private var accent: Color { event.color.map { Color(cgColor: $0) } ?? .blue }

    var body: some View {
        HStack(spacing: 9) {
            Capsule()
                .fill(accent)
                .frame(width: 3.5, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.tail)

                if event.isAllDay {
                    Text("All-day")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 3) {
                        Text(event.start, format: .dateTime.hour().minute())
                        Text("–").foregroundStyle(.tertiary)
                        Text(event.end, format: .dateTime.hour().minute())
                    }
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let url = event.meetingURL, event.end > .now {
                Button("Join") {
                    Haptics.tap(services.settings)
                    NSWorkspace.shared.open(url)
                }
                .buttonStyle(CapsuleButtonStyle(tint: .green))
                .frame(minHeight: 24)
                .accessibilityLabel("Join \(event.title)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .frame(minHeight: 42)
        .background(.white.opacity(0.065), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityElement(children: .contain)
    }
}
