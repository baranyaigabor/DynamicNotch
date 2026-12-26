import SwiftUI

struct CalendarPreviewView: View {
    @Environment(AppServices.self) private var services
    private var calendar: CalendarService { services.calendar }

    var body: some View {
        content.onDisappear { calendar.returnToToday() }
    }

    @ViewBuilder private var content: some View {
        if !services.settings.calendar {
            message("calendar", "Calendar is off")
        } else if !calendar.isAuthorized {
            VStack(spacing: 10) {
                message("calendar.badge.exclamationmark", "See your events here")
                Button("Allow Calendar Access") { Task { await calendar.requestAccess() } }
                    .buttonStyle(CapsuleButtonStyle(tint: .blue))
            }
            .padding(.bottom, 12)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 8) {
                    monthLabel
                    DayWheel(day: Bindable(calendar).selectedDay, today: calendar.today)
                }
                eventList
                    .id(calendar.loadedDay)
                    .transition(.opacity.combined(with: .offset(y: 6)).combined(with: .scale(0.98, anchor: .top)))
            }
            .animation(.smooth(duration: 0.25), value: calendar.loadedDay)
        }
    }

    private var monthLabel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(calendar.selectedDay, format: .dateTime.month(.abbreviated)).font(.system(size: 16, weight: .bold))
                .contentTransition(.numericText())
            Text(calendar.selectedDay, format: .dateTime.year()).font(.system(size: 11)).foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
        .animation(.smooth(duration: 0.3), value: calendar.selectedDay)
        // Fixed, so a wider month name does not move the wheel while it scrolls.
        .frame(width: 38, alignment: .leading)
    }

    @ViewBuilder private var eventList: some View {
        if calendar.events.isEmpty {
            message("checkmark.circle", "No events")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(calendar.events) { event in
                        if event.id != calendar.events.first?.id { Divider().overlay(.white.opacity(0.08)) }
                        EventRow(event: event)
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(.tertiary)
            Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct EventRow: View {
    let event: CalendarEvent

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(event.color.map { Color(cgColor: $0) } ?? .blue).frame(width: 3, height: 26)
            Text(event.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            Spacer(minLength: 4)
            if let url = event.meetingURL, event.end > .now {
                Button("Join") { NSWorkspace.shared.open(url) }.buttonStyle(CapsuleButtonStyle(tint: .green))
            }
            if event.isAllDay {
                Text("All-day").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(event.start, format: .dateTime.hour().minute())
                    Text(event.end, format: .dateTime.hour().minute()).foregroundStyle(.tertiary)
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .frame(height: 34)
        .accessibilityElement(children: .combine)
    }
}
