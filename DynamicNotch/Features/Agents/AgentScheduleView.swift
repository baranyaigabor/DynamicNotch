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
    @State private var day: Date
    @State private var days: Set<Int>
    /// While the button is down: whether the days passed over are being added or taken away.
    @State private var adds: Bool?
    @State private var hoveredDay: Int?

    enum Kind: Int, CaseIterable, Identifiable {
        case now, once, daily, weekly
        var id: Self { self }
        var title: String {
            switch self {
            case .now: "Now"
            case .once: "Once"
            case .daily: "Daily"
            case .weekly: "Weekly"
            }
        }
        var weight: CGFloat {
            switch self {
            case .now: 0.94
            case .once, .daily: 1
            case .weekly: 1.1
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
        var initialDays: Set<Int> = [calendar.component(.weekday, from: reference)]
        // Late in the evening the next full hour is already tomorrow.
        var initialDay = calendar.startOfDay(for: nextHour)

        switch schedule.wrappedValue {
        case .now:
            initialKind = .now
        case .once(let date):
            initialKind = .once
            initialHour = calendar.component(.hour, from: date)
            initialMinute = calendar.component(.minute, from: date)
            initialDay = max(calendar.startOfDay(for: date), calendar.startOfDay(for: reference))
        case .daily(let h, let m):
            initialKind = .daily
            initialHour = h
            initialMinute = m
        case .days(let saved, let h, let m):
            initialKind = .weekly
            initialDays = saved
            initialHour = h
            initialMinute = m
        }

        _kind = State(initialValue: initialKind)
        _hour = State(initialValue: initialHour)
        _minute = State(initialValue: initialMinute)
        _day = State(initialValue: initialDay)
        _days = State(initialValue: initialDays)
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
                Text(day, format: .dateTime.month(.abbreviated).year())
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: day)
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
            // The calendar's own wheel, so it turns and taps the same way.
            DayWheel(day: $day, today: Calendar.current.startOfDay(for: .now), startsToday: true)
        case .daily:
            everyDay
        case .weekly:
            weekStrip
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

    // MARK: Days of the week

    private var orderedWeekdays: [Int] {
        let first = Calendar.current.firstWeekday
        return (0..<7).map { ((first - 1 + $0) % 7) + 1 }
    }

    /// Any number of days. Pressing one switches it, and dragging on does the same to the days passed over.
    private var weekStrip: some View {
        HStack(spacing: 0) {
            ForEach(orderedWeekdays, id: \.self, content: weekdayCell)
        }
        .contentShape(.rect)
        .overlay {
            GeometryReader { geometry in
                Color.clear.contentShape(.rect).gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    let index = Int(value.location.x / max(geometry.size.width, 1) * 7)
                    paint(orderedWeekdays[min(max(index, 0), 6)])
                }.onEnded { _ in adds = nil })
                .onContinuousHover { phase in
                    guard case .active(let point) = phase else { return hoveredDay = nil }
                    hoveredDay = orderedWeekdays[min(max(Int(point.x / max(geometry.size.width, 1) * 7), 0), 6)]
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
    }

    private func weekdayCell(_ weekday: Int) -> some View {
        let isSelected = days.contains(weekday), isWeekend = weekday == 1 || weekday == 7
        return Text(Calendar.current.veryShortWeekdaySymbols[weekday - 1])
            .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
            .foregroundStyle(isSelected ? AnyShapeStyle(.black) : isWeekend ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            .frame(width: 26, height: 26)
            .background(isSelected ? .white : .white.opacity(hoveredDay == weekday ? 0.16 : 0.08), in: .circle)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isSelected)
            .accessibilityElement()
            .accessibilityLabel(Calendar.current.weekdaySymbols[weekday - 1])
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction {
                paint(weekday)
                adds = nil
            }
    }

    private func paint(_ weekday: Int) {
        let isPress = adds == nil, adding = adds ?? !days.contains(weekday)
        adds = adding
        guard days.contains(weekday) != adding else { return }
        if adding { days.insert(weekday) } else { days.remove(weekday) }
        isPress ? Haptics.tap(services.settings) : Haptics.detent(services.settings)
    }

    /// One band instead of circles: this is a span to read, not a row of buttons.
    private var everyDay: some View {
        HStack(spacing: 0) {
            ForEach(orderedWeekdays, id: \.self) { weekday in
                Text(Calendar.current.veryShortWeekdaySymbols[weekday - 1]).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.9))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 26)
        .background(.white.opacity(0.13), in: .capsule)
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    private var summaryRow: some View {
        let parts = AgentScheduleSummary.parts(builtSchedule, now: .now)
        return Group {
            // The line above already says it.
            if kind == .now {
                Color.clear
            } else if let obstacle {
                HStack(spacing: 5) {
                    Image(systemName: isPast ? "clock.badge.exclamationmark" : "calendar.badge.exclamationmark")
                        .font(.system(size: 11, weight: .semibold))
                    Text(obstacle)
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
        .accessibilityLabel(obstacle ?? AgentScheduleSummary.describe(builtSchedule, now: .now))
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
                .disabled(obstacle != nil)
                .opacity(obstacle == nil ? 1 : 0.4)
            }
        }
    }

    // MARK: Helpers

    private func confirm() {
        guard obstacle == nil else { return }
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

    /// Why this cannot be applied.
    private var obstacle: String? {
        if isPast { return "That time has passed" }
        return kind == .weekly && days.isEmpty ? "Choose at least one day" : nil
    }

    private var isPast: Bool {
        if case .once(let date) = builtSchedule { date <= .now } else { false }
    }

    private var builtSchedule: AgentTask.Schedule {
        switch kind {
        case .now:
            return .now
        case .once:
            return .once(Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day)
        case .daily:
            return .daily(hour: hour, minute: minute)
        case .weekly:
            return .days(days, hour: hour, minute: minute)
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
        case .days(let days, _, _):
            guard let next = schedule.nextRun(after: now, calendar: calendar) else { return Parts(primary: "Choose at least one day", secondary: nil) }
            let time = next.formatted(.dateTime.hour().minute())
            return Parts(primary: "\(names(of: days, calendar)) at \(time)", secondary: "next in \(relativeDuration(from: now, to: next))")
        }
    }

    private static func names(of days: Set<Int>, _ calendar: Calendar) -> String {
        if days.count == 7 { return "Every day" }
        if days == AgentTask.Schedule.workweek { return "Weekdays" }
        if days == [1, 7] { return "Weekends" }
        let ordered = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }.filter(days.contains)
        if ordered.count == 1 { return "Every \(calendar.weekdaySymbols[ordered[0] - 1])" }
        return ordered.map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: ", ")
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
