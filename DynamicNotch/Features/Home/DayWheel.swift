import SwiftUI

/// Calendar days as consecutive integers, so the wheel can scroll through them lazily.
enum DayIndex {
    private static let reference = DateComponents(year: 2001, month: 1, day: 1)

    static func index(of date: Date, calendar: Calendar = .current) -> Int {
        guard let start = calendar.date(from: reference) else { return 0 }
        return calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: date)).day ?? 0
    }

    static func date(at index: Int, calendar: Calendar = .current) -> Date {
        guard let start = calendar.date(from: reference), let day = calendar.date(byAdding: .day, value: index, to: start) else { return .now }
        return calendar.startOfDay(for: day)
    }
}

/// Endless day strip. The day in the middle is the selected one; every day that
/// passes the middle gives a tap. Cells are created only while visible.
struct DayWheel: View {
    @Environment(AppServices.self) private var services
    @State private var position: ScrollPosition
    /// The day in the middle, read from the scroll offset.
    @State private var centered: Int
    /// Set while an animation runs, so the days it passes are not selected one by one.
    @State private var target: Int?
    @State private var isSettled = false
    /// The day under the middle while it is before `first`, where nothing can be selected.
    @State private var overshoot: Int?
    @State private var isTouched = false
    @Binding private var day: Date
    private let today: Date
    private let days: ClosedRange<Int>
    /// Earlier days are dimmed, and the wheel springs back from them.
    private let first: Int?
    private let visibleDays: Int

    /// A century each way, which no swipe reaches.
    private static let reach = 36_500

    init(day: Binding<Date>, today: Date, startsToday: Bool = false, visibleDays: Int = 7) {
        let now = DayIndex.index(of: today), index = DayIndex.index(of: day.wrappedValue)
        _day = day
        self.today = today
        first = startsToday ? now : nil
        self.visibleDays = max(1, visibleDays)
        days = (now - Self.reach)...(now + Self.reach)
        _centered = State(initialValue: index)
        _position = State(initialValue: ScrollPosition(id: index, anchor: .center))
    }

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous week", -7)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(days, id: \.self) { index in
                        cell(index).containerRelativeFrame(.horizontal, count: visibleDays, spacing: 0)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.never)
            .scrollPosition($position, anchor: .center)
            .scrollTargetBehavior(.viewAligned)
            .onScrollGeometryChange(for: Int?.self) { [first = days.lowerBound, count = days.count] geometry in
                // From the whole content: a rounded cell width would drift over thousands of days.
                let cell = geometry.contentSize.width / CGFloat(count)
                return cell > 0 ? first + Int((geometry.visibleRect.midX / cell).rounded(.down)) : nil
            } action: { _, index in
                guard isSettled, let index, days.contains(index) else { return }
                if let first, index < first {
                    overshoot = index
                    if target == nil, centered != first { select(first) }
                    return
                }
                overshoot = nil
                if let target { if index == target { self.target = nil } } else if index != centered { select(index) }
            }
            .onScrollPhaseChange { _, phase in
                // A finger on the trackpad takes over from any running animation.
                if phase == .interacting || phase == .idle { target = nil }
                isTouched = phase == .interacting || phase == .tracking
                if phase == .idle { springBack() }
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
            arrow("chevron.right", "Next week", 7)
        }
        .frame(height: 40)
        // The lazy stack only estimates its first offset, which can be a day off.
        // Nothing is selected until that is corrected.
        .task {
            position.scrollTo(id: centered, anchor: .center)
            try? await Task.sleep(for: .milliseconds(200))
            isSettled = true
        }
        // A mouse wheel may stop here without reporting that it did.
        .task(id: overshoot) {
            guard overshoot != nil else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled, !isTouched { springBack() }
        }
        // Changes from outside, such as midnight or the return to today.
        .onChange(of: day) { _, day in
            let index = DayIndex.index(of: day)
            if index != centered { move(to: index) }
        }
    }

    private func springBack() {
        guard overshoot != nil, let first else { return }
        target = first
        withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: first, anchor: .center) }
    }

    private func move(to wanted: Int) {
        let index = max(wanted, first ?? wanted)
        guard index != centered, days.contains(index) else { return }
        target = index
        select(index)
        withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: index, anchor: .center) }
    }

    private func select(_ index: Int) {
        centered = index
        let new = DayIndex.date(at: index)
        guard new != day else { return }
        Haptics.detent(services.settings)
        day = new
    }

    private func cell(_ index: Int) -> some View {
        let day = DayIndex.date(at: index), isToday = day == today, isSelected = index == centered
        let isOver = first.map { index < $0 } ?? false
        // The colors of Apple's Calendar: today is red, any other selected day white.
        let number: Color = isSelected ? (isToday ? .white : .black) : isToday ? .red : Calendar.current.isDateInWeekend(day) ? .secondary : .primary
        return Button { move(to: index) } label: {
            VStack(spacing: 2) {
                Text(day, format: .dateTime.weekday(.narrow))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                Text(day, format: .dateTime.day())
                    .font(.system(size: 13, weight: isToday || isSelected ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(number)
                    .frame(width: 24, height: 24)
                    .background { Circle().fill(isToday ? Color.red : .white).opacity(isSelected ? 1 : 0).scaleEffect(isSelected ? 1 : 0.6) }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .animation(.easeOut(duration: 0.18), value: isSelected)
        }
        .buttonStyle(.plain)
        .disabled(isOver)
        .opacity(isOver ? 0.35 : 1)
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func arrow(_ symbol: String, _ label: String, _ offset: Int) -> some View {
        Button { move(to: centered + offset) } label: {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 16, height: 34).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(offset < 0 && centered == first)
        .opacity(offset < 0 && centered == first ? 0.3 : 1)
        .accessibilityLabel(label)
    }
}
