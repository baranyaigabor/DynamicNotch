import SwiftUI

/// In-place schedule picker using the same NumberWheel controls as the timer.
struct AgentScheduleView: View {
    @Environment(AppServices.self) private var services
    @Binding var schedule: AgentTask.Schedule
    let onDismiss: () -> Void

    @State private var kind: Kind = .now
    @State private var hour = 9
    @State private var minute = 0
    @State private var dayOffset = 0
    @State private var weekday = 2
    @State private var isLoaded = false

    private enum Kind: String, CaseIterable, Identifiable {
        case now, once, daily, weekdays, weekly
        var id: Self { self }
        var title: String {
            switch self {
            case .now: "Now"
            case .once: "Once"
            case .daily: "Daily"
            case .weekdays: "Weekdays"
            case .weekly: "Weekly"
            }
        }
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("When to run")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 5) {
                    ForEach(Kind.allCases) { item in
                        Button {
                            Haptics.tap(services.settings)
                            kind = item
                        } label: {
                            Text(item.title)
                                .font(.system(size: 11, weight: kind == item ? .semibold : .medium))
                                .foregroundStyle(kind == item ? .black : .white)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 26)
                                .background(kind == item ? Color.white : .white.opacity(0.1), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(kind == item ? .isSelected : [])
                    }
                }

                if kind == .once {
                    onceDayPicker
                } else if kind == .weekly {
                    weekdayPicker
                } else {
                    Text(kindHint)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .frame(height: 26, alignment: .leading)
                }

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    Button("Cancel") {
                        Haptics.tap(services.settings)
                        onDismiss()
                    }
                    .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))

                    Button("Apply") {
                        Haptics.tap(services.settings)
                        schedule = builtSchedule
                        onDismiss()
                    }
                    .buttonStyle(CapsuleButtonStyle(tint: .blue))
                    .disabled(isPast)
                    .opacity(isPast ? 0.4 : 1)

                    if isPast { Text("That time has passed").font(.system(size: 10.5)).foregroundStyle(.orange) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if kind != .now, isLoaded {
                Divider().overlay(.white.opacity(0.1))
                HStack(spacing: 6) {
                    NumberWheel(title: "HR", spokenUnit: "hours", count: 24, value: $hour)
                    Text(":")
                        .font(.system(size: 22, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.top, 10)
                        .accessibilityHidden(true)
                    NumberWheel(title: "MIN", spokenUnit: "minutes", count: 60, value: $minute)
                }
                .padding(.trailing, 8)
            }
        }
        .onAppear(perform: loadInitial)
        .onKeyPress(.escape) {
            onDismiss()
            return .handled
        }
    }

    private var onceDayPicker: some View {
        let options: [(Int, String)] = [(0, "Today"), (1, "Tomorrow"), (2, dayLabel(offset: 2)), (3, dayLabel(offset: 3))]
        return HStack(spacing: 5) {
            ForEach(options, id: \.0) { offset, label in
                Button {
                    Haptics.tap(services.settings)
                    dayOffset = offset
                } label: {
                    Text(label)
                        .font(.system(size: 10.5, weight: dayOffset == offset ? .semibold : .medium))
                        .foregroundStyle(dayOffset == offset ? .white : .secondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 24)
                        .background(dayOffset == offset ? .blue.opacity(0.45) : .white.opacity(0.07), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 26, alignment: .leading)
    }

    private var weekdayPicker: some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols
        // Monday-first order (2..7, 1) matches macOS locale convention cleanly.
        let order = [2, 3, 4, 5, 6, 7, 1]
        return HStack(spacing: 4) {
            ForEach(order, id: \.self) { day in
                Button {
                    Haptics.tap(services.settings)
                    weekday = day
                } label: {
                    Text(symbols[day - 1])
                        .font(.system(size: 10.5, weight: weekday == day ? .bold : .medium))
                        .foregroundStyle(weekday == day ? .white : .secondary)
                        .frame(width: 26, height: 24)
                        .background(weekday == day ? .blue.opacity(0.5) : .white.opacity(0.07), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[day - 1])
                .accessibilityAddTraits(weekday == day ? .isSelected : [])
            }
        }
        .frame(height: 26, alignment: .leading)
    }

    private var kindHint: String {
        switch kind {
        case .now: "Runs immediately when you send."
        case .daily: "Runs every day at the selected time."
        case .weekdays: "Runs Monday through Friday at the selected time."
        case .once, .weekly: ""
        }
    }

    private func dayLabel(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now) ?? .now
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    private func loadInitial() {
        let calendar = Calendar.current
        let nextHour = calendar.date(byAdding: .hour, value: 1, to: .now) ?? .now
        hour = calendar.component(.hour, from: nextHour)
        minute = 0
        weekday = calendar.component(.weekday, from: .now)
        // Late in the evening the next full hour is already tomorrow.
        dayOffset = calendar.isDateInToday(nextHour) ? 0 : 1

        switch schedule {
        case .now:
            kind = .now
        case .once(let date):
            kind = .once
            hour = calendar.component(.hour, from: date)
            minute = calendar.component(.minute, from: date)
            let start = calendar.startOfDay(for: .now)
            let target = calendar.startOfDay(for: date)
            let diff = calendar.dateComponents([.day], from: start, to: target).day ?? 0
            dayOffset = max(0, min(3, diff))
        case .daily(let h, let m):
            kind = .daily
            hour = h
            minute = m
        case .weekdays(let h, let m):
            kind = .weekdays
            hour = h
            minute = m
        case .weekly(let w, let h, let m):
            kind = .weekly
            weekday = w
            hour = h
            minute = m
        }
        isLoaded = true
    }

    private var isPast: Bool {
        if case .once(let date) = builtSchedule { date <= .now } else { false }
    }

    private var builtSchedule: AgentTask.Schedule {
        switch kind {
        case .now:
            return .now
        case .once:
            let calendar = Calendar.current
            let base = calendar.date(byAdding: .day, value: dayOffset, to: .now) ?? .now
            let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
            return .once(date)
        case .daily:
            return .daily(hour: hour, minute: minute)
        case .weekdays:
            return .weekdays(hour: hour, minute: minute)
        case .weekly:
            return .weekly(weekday: weekday, hour: hour, minute: minute)
        }
    }
}
