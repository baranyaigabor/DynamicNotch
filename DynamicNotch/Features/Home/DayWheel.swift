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
    private let days: ClosedRange<Int>

    private static let visibleDays = 7
    /// A century each way, which no swipe reaches.
    private static let reach = 36_500

    private var calendar: CalendarService { services.calendar }

    init(today: Date) {
        let index = DayIndex.index(of: today)
        days = (index - Self.reach)...(index + Self.reach)
        _centered = State(initialValue: index)
        _position = State(initialValue: ScrollPosition(id: index, anchor: .center))
    }

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous week", -7)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(days, id: \.self) { index in
                        cell(index).containerRelativeFrame(.horizontal, count: Self.visibleDays, spacing: 0)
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
                if let target { if index == target { self.target = nil } } else if index != centered { select(index) }
            }
            .onScrollPhaseChange { _, phase in
                // A finger on the trackpad takes over from any running animation.
                if phase == .interacting || phase == .idle { target = nil }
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
        // Changes from outside, such as midnight or the return to today.
        .onChange(of: calendar.selectedDay) { _, day in
            let index = DayIndex.index(of: day)
            if index != centered { move(to: index) }
        }
    }

    private func move(to index: Int) {
        guard index != centered, days.contains(index) else { return }
        target = index
        select(index)
        withAnimation(.smooth(duration: 0.35)) { position.scrollTo(id: index, anchor: .center) }
    }

    private func select(_ index: Int) {
        centered = index
        let day = DayIndex.date(at: index)
        guard day != calendar.selectedDay else { return }
        Haptics.detent(services.settings)
        calendar.selectedDay = day
    }

    private func cell(_ index: Int) -> some View {
        let day = DayIndex.date(at: index), isToday = day == calendar.today, isSelected = index == centered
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
        .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func arrow(_ symbol: String, _ label: String, _ offset: Int) -> some View {
        Button { move(to: centered + offset) } label: {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 16, height: 34).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
