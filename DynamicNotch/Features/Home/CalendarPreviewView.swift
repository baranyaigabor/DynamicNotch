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
                    weekStrip
                }
                eventList
            }
        }
    }

    private var monthLabel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(calendar.selectedDay, format: .dateTime.month(.abbreviated)).font(.system(size: 16, weight: .bold))
            Text(calendar.selectedDay, format: .dateTime.year()).font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    private var weekStrip: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous week", -1)
            ForEach(calendar.week, id: \.self) { day in
                let isToday = day == calendar.today, isSelected = day == calendar.selectedDay
                Button { Haptics.tap(services.settings); calendar.selectedDay = day } label: {
                    VStack(spacing: 2) {
                        Text(day, format: .dateTime.weekday(.narrow)).font(.system(size: 9, weight: .medium)).foregroundStyle(.secondary)
                        Text(day, format: .dateTime.day())
                            .font(.system(size: 12, weight: isToday || isSelected ? .bold : .regular))
                            .frame(width: 24, height: 24)
                            .background(isToday ? Color.blue : isSelected ? .white.opacity(0.2) : .clear, in: .circle)
                            .overlay { if isToday && isSelected { Circle().strokeBorder(.white.opacity(0.7), lineWidth: 1.5) } }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            arrow("chevron.right", "Next week", 1)
        }
    }

    private func arrow(_ symbol: String, _ label: String, _ value: Int) -> some View {
        Button { Haptics.tap(services.settings); calendar.moveWeek(by: value) } label: {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).frame(width: 16, height: 34).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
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
