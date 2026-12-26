import SwiftUI

/// In-place schedule picker aligned with the Home tab's two-column split.
struct AgentScheduleView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var schedule: AgentTask.Schedule
    let onDismiss: () -> Void
    @FocusState private var isFocused: Bool

    @State private var kind: Kind
    @State private var hour: Int
    @State private var minute: Int
    @State private var dayOffset: Int
    @State private var weekPage: Int
    @State private var weekday: Int
    @State private var dayDragActive = false
    @State private var hoveredOnceOffset: Int?
    @State private var hoveredWeekday: Int?

    enum Kind: Int, CaseIterable, Identifiable {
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
        var weight: CGFloat {
            switch self {
            case .now: 0.96
            case .once: 1.00
            case .daily: 1.00
            case .weekdays: 1.44
            case .weekly: 1.16
            }
        }
    }

    init(schedule: Binding<AgentTask.Schedule>, onDismiss: @escaping () -> Void) {
        _schedule = schedule
        self.onDismiss = onDismiss

        let reference = Date.now
        let calendar = Calendar.current
        let nextHour = calendar.date(byAdding: .hour, value: 1, to: reference) ?? reference
        var initialKind: Kind = .now
        var initialHour = calendar.component(.hour, from: nextHour)
        var initialMinute = 0
        var initialWeekday = calendar.component(.weekday, from: reference)
        // Late in the evening the next full hour is already tomorrow.
        var initialDayOffset = calendar.isDate(nextHour, inSameDayAs: reference) ? 0 : 1

        switch schedule.wrappedValue {
        case .now:
            initialKind = .now
        case .once(let date):
            initialKind = .once
            initialHour = calendar.component(.hour, from: date)
            initialMinute = calendar.component(.minute, from: date)
            let start = calendar.startOfDay(for: reference)
            let target = calendar.startOfDay(for: date)
            let diff = calendar.dateComponents([.day], from: start, to: target).day ?? 0
            initialDayOffset = max(0, diff)
        case .daily(let h, let m):
            initialKind = .daily
            initialHour = h
            initialMinute = m
        case .weekdays(let h, let m):
            initialKind = .weekdays
            initialHour = h
            initialMinute = m
        case .weekly(let w, let h, let m):
            initialKind = .weekly
            initialWeekday = w
            initialHour = h
            initialMinute = m
        }

        _kind = State(initialValue: initialKind)
        _hour = State(initialValue: initialHour)
        _minute = State(initialValue: initialMinute)
        _dayOffset = State(initialValue: initialDayOffset)
        _weekPage = State(initialValue: initialDayOffset / 7)
        _weekday = State(initialValue: initialWeekday)
    }

    var body: some View {
        HStack(spacing: 18) {
            leftColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider().overlay(.white.opacity(0.1))
            rightColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Keys only arrive where the focus is.
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(.escape) {
            Haptics.tap(services.settings)
            onDismiss()
            return .handled
        }
        .onKeyPress(.return) {
            guard !isPast else { return .handled }
            confirm()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            stepKind(by: -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            stepKind(by: 1)
            return .handled
        }
    }

    // MARK: Left Column

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerRow
                .padding(.bottom, 10)
            ScheduleSegmentedControl(
                selection: $kind,
                reduceMotion: reduceMotion,
                onTapChange: { Haptics.tap(services.settings) },
                onDragChange: { Haptics.detent(services.settings) }
            )
            Spacer(minLength: 8)
            detailSlot
                .frame(height: 42)
            Spacer(minLength: 8)
            summaryRow
        }
        .padding(.vertical, 6)
    }

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("When to run")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if kind == .once {
                Text(selectedOnceDate, format: .dateTime.month(.abbreviated).year())
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selectedOnceDate)
            }
        }
        .frame(height: 16)
    }

    @ViewBuilder
    private var detailSlot: some View {
        switch kind {
        case .now:
            nowCallout
        case .once:
            onceDayStrip
        case .daily:
            cadenceStrip(activeWeekdays: Set(1...7))
        case .weekdays:
            cadenceStrip(activeWeekdays: Set(2...6))
        case .weekly:
            weeklyDayStrip
        }
    }

    private var nowCallout: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 24, height: 24)
                .background(.white.opacity(0.11), in: .circle)
            Text("Starts as soon as you send it")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.88))
            Spacer(minLength: 0)
        }
        .padding(.leading, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    // MARK: Day Strips (Calendar-matched cells, no horizontal ScrollView)

    private var orderedWeekdays: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { ((first - 1 + $0) % 7) + 1 }
    }

    private var onceDayStrip: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let offsets = (0..<7).map { weekPage * 7 + $0 }
        return HStack(spacing: 0) {
            weekArrow("chevron.left", label: "Previous week", enabled: weekPage > 0) {
                guard weekPage > 0 else { return }
                Haptics.tap(services.settings)
                weekPage -= 1
                dayOffset = max(0, dayOffset - 7)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(offsets, id: \.self) { offset in
                        let day = calendar.date(byAdding: .day, value: offset, to: today) ?? today
                        onceDayCell(offset: offset, day: day, isToday: offset == 0, isSelected: dayOffset == offset)
                    }
                }
                .contentShape(.rect)
                .gesture(dayStripGesture(width: geo.size.width, values: offsets, current: { dayOffset }) { dayOffset = $0 })
            }
            weekArrow("chevron.right", label: "Next week", enabled: weekPage < 52) {
                guard weekPage < 52 else { return }
                Haptics.tap(services.settings)
                weekPage += 1
                dayOffset += 7
            }
        }
    }

    private func onceDayCell(offset: Int, day: Date, isToday: Bool, isSelected: Bool) -> some View {
        // Matches DayWheel: today is red, any other selected day white.
        let isHovered = hoveredOnceOffset == offset && !isSelected
        let numberColor: Color = isSelected ? (isToday ? .white : .black)
            : isToday ? .red
            : Calendar.current.isDateInWeekend(day) ? .secondary : .primary
        return VStack(spacing: 2) {
            Text(day, format: .dateTime.weekday(.narrow))
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(isSelected ? .primary : .secondary)
            Text(day, format: .dateTime.day())
                .font(.system(size: 13, weight: isToday || isSelected ? .semibold : .regular).monospacedDigit())
                .foregroundStyle(numberColor)
                .frame(width: 24, height: 24)
                .background {
                    Circle()
                        .fill(isSelected ? (isToday ? Color.red : .white) : .white.opacity(isHovered ? 0.11 : 0))
                        .scaleEffect(isSelected || isHovered ? 1 : (reduceMotion ? 1 : 0.6))
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { hovering in
            hoveredOnceOffset = hovering ? offset : (hoveredOnceOffset == offset ? nil : hoveredOnceOffset)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
        .accessibilityElement()
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction {
            if offset != dayOffset {
                Haptics.tap(services.settings)
                dayOffset = offset
            }
        }
    }

    private var weeklyDayStrip: some View {
        let calendar = Calendar.current
        let symbols = calendar.veryShortWeekdaySymbols
        let fullNames = calendar.weekdaySymbols
        let days = orderedWeekdays
        return HStack(spacing: 0) {
            Color.clear.frame(width: 24)
            GeometryReader { geo in
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        let isSelected = weekday == day
                        let isHovered = hoveredWeekday == day && !isSelected
                        let isWeekend = day == 1 || day == 7
                        let foreground: Color = isSelected ? .black : (isWeekend ? .secondary : .primary)
                        Text(symbols[day - 1])
                            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(foreground)
                            .frame(width: 24, height: 24)
                            .background {
                                Circle()
                                    .fill(isSelected ? .white : .white.opacity(isHovered ? 0.13 : 0.06))
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .onHover { hovering in
                                hoveredWeekday = hovering ? day : (hoveredWeekday == day ? nil : hoveredWeekday)
                            }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
                            .accessibilityElement()
                            .accessibilityLabel(fullNames[day - 1])
                            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction {
                                if weekday != day {
                                    Haptics.tap(services.settings)
                                    weekday = day
                                }
                            }
                    }
                }
                .contentShape(.rect)
                .gesture(dayStripGesture(width: geo.size.width, values: days, current: { weekday }) { weekday = $0 })
            }
            Color.clear.frame(width: 24)
        }
    }

    /// One band over the days instead of circles: this is a span to read, not a row of buttons.
    private func cadenceStrip(activeWeekdays: Set<Int>) -> some View {
        let symbols = Calendar.current.veryShortWeekdaySymbols, days = orderedWeekdays
        return HStack(spacing: 0) {
            Color.clear.frame(width: 24)
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element) { index, day in
                    let isActive = activeWeekdays.contains(day)
                    let starts = index == 0 || !activeWeekdays.contains(days[index - 1])
                    let ends = index == days.count - 1 || !activeWeekdays.contains(days[index + 1])
                    Text(symbols[day - 1])
                        .font(.system(size: 13, weight: isActive ? .medium : .regular))
                        .foregroundStyle(.white.opacity(isActive ? 0.9 : 0.3))
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background {
                            if isActive {
                                UnevenRoundedRectangle(topLeadingRadius: starts ? 13 : 0, bottomLeadingRadius: starts ? 13 : 0,
                                                       bottomTrailingRadius: ends ? 13 : 0, topTrailingRadius: ends ? 13 : 0, style: .continuous)
                                    .fill(.white.opacity(0.13))
                            }
                        }
                }
            }
            Color.clear.frame(width: 24)
        }
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    /// Click fires `Haptics.tap` once on real change; dragging across cells fires `Haptics.detent` per cell crossed.
    private func dayStripGesture<Value: Equatable>(
        width: CGFloat,
        values: [Value],
        current: @escaping () -> Value,
        set: @escaping (Value) -> Void
    ) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard width > 0, !values.isEmpty else { return }
                if abs(value.translation.width) > 4 { dayDragActive = true }
                guard dayDragActive else { return }
                let idx = max(0, min(values.count - 1, Int(value.location.x / (width / CGFloat(values.count)))))
                let target = values[idx]
                if target != current() {
                    set(target)
                    Haptics.detent(services.settings)
                }
            }
            .onEnded { value in
                defer { dayDragActive = false }
                guard width > 0, !values.isEmpty else { return }
                let idx = max(0, min(values.count - 1, Int(value.location.x / (width / CGFloat(values.count)))))
                let target = values[idx]
                if target != current() {
                    set(target)
                    if dayDragActive { Haptics.detent(services.settings) } else { Haptics.tap(services.settings) }
                }
            }
    }

    private func weekArrow(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(.secondary)
                .opacity(enabled ? 1 : 0.25)
                .frame(width: 24, height: 36)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private var summaryRow: some View {
        let parts = AgentScheduleSummary.parts(builtSchedule, now: .now)
        return Group {
            // The line above already says it.
            if kind == .now {
                Color.clear
            } else if isPast {
                HStack(spacing: 5) {
                    Image(systemName: "clock.badge.exclamationmark")
                        .font(.system(size: 11, weight: .semibold))
                    Text("That time has passed")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.orange)
            } else {
                HStack(spacing: 0) {
                    Text(parts.primary)
                        .foregroundStyle(.white.opacity(0.88))
                    if let secondary = parts.secondary {
                        Text(" · \(secondary)")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11.5, weight: .medium))
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(height: 18, alignment: .leading)
        .accessibilityLabel(isPast ? "That time has passed" : AgentScheduleSummary.describe(builtSchedule, now: .now))
    }

    // MARK: Right Column

    private var rightColumn: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                NumberWheel(title: "HR", spokenUnit: "hours", count: 24, value: $hour)
                Text(":")
                    .font(.system(size: 22, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
                    .accessibilityHidden(true)
                NumberWheel(title: "MIN", spokenUnit: "minutes", count: 60, value: $minute)
            }
            .opacity(kind == .now ? 0.22 : 1)
            .scaleEffect(kind == .now ? 0.96 : 1)
            .allowsHitTesting(kind != .now)
            .accessibilityHidden(kind == .now)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.22), value: kind == .now)

            HStack(spacing: 8) {
                Button {
                    Haptics.tap(services.settings)
                    onDismiss()
                } label: {
                    Text("Cancel")
                        .frame(minHeight: 16)
                }
                .buttonStyle(CapsuleButtonStyle(tint: .white.opacity(0.16)))

                Button(action: confirm) {
                    Text("Apply")
                        .frame(minHeight: 16)
                }
                .buttonStyle(CapsuleButtonStyle(tint: .blue))
                .disabled(isPast)
                .opacity(isPast ? 0.4 : 1)
            }
        }
    }

    // MARK: Helpers

    private func confirm() {
        guard !isPast else { return }
        Haptics.tap(services.settings)
        schedule = builtSchedule
        onDismiss()
    }

    private func stepKind(by delta: Int) {
        let all = Kind.allCases
        guard let idx = all.firstIndex(of: kind) else { return }
        let nextIdx = max(0, min(all.count - 1, idx + delta))
        guard nextIdx != idx else { return }
        Haptics.tap(services.settings)
        kind = all[nextIdx]
    }

    private var selectedOnceDate: Date {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        return calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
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
            let base = selectedOnceDate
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

// MARK: Segmented Control

/// Single-track segmented control with a sliding thumb, click and drag selection, and keyboard/VoiceOver support.
private struct ScheduleSegmentedControl: View {
    @Binding var selection: AgentScheduleView.Kind
    let reduceMotion: Bool
    let onTapChange: () -> Void
    let onDragChange: () -> Void

    @State private var isDragging = false

    private var kinds: [AgentScheduleView.Kind] { AgentScheduleView.Kind.allCases }
    private var totalWeight: CGFloat { kinds.reduce(0) { $0 + $1.weight } }

    var body: some View {
        GeometryReader { geo in
            let inset: CGFloat = 2.5
            let innerWidth = max(0, geo.size.width - inset * 2)
            let thumb = frame(for: selection, innerWidth: innerWidth, inset: inset)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.white.opacity(0.09))

                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(.white.opacity(0.21))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .strokeBorder(.white.opacity(0.09), lineWidth: 0.5)
                    }
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                    .frame(width: thumb.width, height: max(0, geo.size.height - inset * 2))
                    .offset(x: thumb.minX)
                    .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.84), value: selection)

                HStack(spacing: 0) {
                    ForEach(kinds) { item in
                        let w = innerWidth * (item.weight / totalWeight)
                        Text(item.title)
                            .font(.system(size: 11, weight: selection == item ? .semibold : .medium))
                            .foregroundStyle(selection == item ? .white : .white.opacity(0.65))
                            .lineLimit(1)
                            .frame(width: w, height: geo.size.height)
                            .accessibilityElement()
                            .accessibilityLabel(item.title)
                            .accessibilityAddTraits(selection == item ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction {
                                if selection != item {
                                    selection = item
                                    onTapChange()
                                }
                            }
                    }
                }
                .padding(.horizontal, inset)
            }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if abs(value.translation.width) > 4 { isDragging = true }
                        guard isDragging else { return }
                        let target = kind(at: value.location.x, innerWidth: innerWidth, inset: inset)
                        if target != selection {
                            selection = target
                            onDragChange()
                        }
                    }
                    .onEnded { value in
                        defer { isDragging = false }
                        let target = kind(at: value.location.x, innerWidth: innerWidth, inset: inset)
                        if target != selection {
                            selection = target
                            if isDragging { onDragChange() } else { onTapChange() }
                        }
                    }
            )
        }
        .frame(height: 29)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Schedule frequency")
    }

    private func frame(for kind: AgentScheduleView.Kind, innerWidth: CGFloat, inset: CGFloat) -> (minX: CGFloat, width: CGFloat) {
        var x = inset
        for item in kinds {
            let w = innerWidth * (item.weight / totalWeight)
            if item == kind { return (x, w) }
            x += w
        }
        return (inset, 0)
    }

    private func kind(at x: CGFloat, innerWidth: CGFloat, inset: CGFloat) -> AgentScheduleView.Kind {
        var cursor = inset
        for item in kinds {
            let w = innerWidth * (item.weight / totalWeight)
            if x < cursor + w { return item }
            cursor += w
        }
        return kinds.last ?? .now
    }
}

// MARK: Plain-Language Summary

enum AgentScheduleSummary {
    struct Parts: Equatable {
        let primary: String
        let secondary: String?
    }

    static func describe(_ schedule: AgentTask.Schedule, now: Date = .now, calendar: Calendar = .current) -> String {
        let p = parts(schedule, now: now, calendar: calendar)
        return p.secondary.map { "\(p.primary) · \($0)" } ?? p.primary
    }

    static func parts(_ schedule: AgentTask.Schedule, now: Date = .now, calendar: Calendar = .current) -> Parts {
        switch schedule {
        case .now:
            return Parts(primary: "Starts as soon as you send it", secondary: nil)
        case .once:
            guard let next = schedule.nextRun(after: now, calendar: calendar) else {
                return Parts(primary: "That time has passed", secondary: nil)
            }
            let time = next.formatted(.dateTime.hour().minute())
            let rel = "in \(relativeDuration(from: now, to: next))"
            if calendar.isDate(next, inSameDayAs: now) {
                return Parts(primary: "Today at \(time)", secondary: rel)
            }
            if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(next, inSameDayAs: tomorrow) {
                return Parts(primary: "Tomorrow at \(time)", secondary: rel)
            }
            let day = next.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            return Parts(primary: "\(day) at \(time)", secondary: rel)
        case .daily:
            guard let next = schedule.nextRun(after: now, calendar: calendar) else { return Parts(primary: "", secondary: nil) }
            let time = next.formatted(.dateTime.hour().minute())
            return Parts(primary: "Every day at \(time)", secondary: "next in \(relativeDuration(from: now, to: next))")
        case .weekdays:
            guard let next = schedule.nextRun(after: now, calendar: calendar) else { return Parts(primary: "", secondary: nil) }
            let time = next.formatted(.dateTime.hour().minute())
            return Parts(primary: "Weekdays at \(time)", secondary: "next in \(relativeDuration(from: now, to: next))")
        case .weekly(let weekday, _, _):
            guard let next = schedule.nextRun(after: now, calendar: calendar) else { return Parts(primary: "", secondary: nil) }
            let dayName = calendar.weekdaySymbols[max(0, min(6, weekday - 1))]
            let time = next.formatted(.dateTime.hour().minute())
            return Parts(primary: "Every \(dayName) at \(time)", secondary: "next in \(relativeDuration(from: now, to: next))")
        }
    }

    static func relativeDuration(from now: Date, to target: Date) -> String {
        let seconds = max(0, Int(target.timeIntervalSince(now).rounded()))
        if seconds < 60 { return "under a min" }
        if seconds < 3600 {
            let minutes = seconds / 60
            return minutes == 1 ? "1 min" : "\(minutes) min"
        }
        if seconds < 86400 {
            let hours = Int((Double(seconds) / 3600).rounded())
            return hours == 1 ? "1 hour" : "\(hours) hours"
        }
        let days = Int((Double(seconds) / 86400).rounded())
        return days == 1 ? "1 day" : "\(days) days"
    }
}
