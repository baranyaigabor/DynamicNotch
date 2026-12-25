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
    @State private var centered: Int?
    private let days: ClosedRange<Int>

    private static let visibleDays = 7
    /// A century each way, which no swipe reaches.
    private static let reach = 36_500

    private var calendar: CalendarService { services.calendar }

    init(today: Date) {
        let index = DayIndex.index(of: today)
        days = (index - Self.reach)...(index + Self.reach)
        _centered = State(initialValue: index)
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
            .scrollPosition(id: $centered, anchor: .center)
            .defaultScrollAnchor(.center)
            .scrollTargetBehavior(.viewAligned)
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.88), .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
            }
            arrow("chevron.right", "Next week", 7)
        }
        .frame(height: 40)
        .onChange(of: centered) { _, index in
            guard let index, index != DayIndex.index(of: calendar.selectedDay) else { return }
            Haptics.tap(services.settings)
            calendar.selectedDay = DayIndex.date(at: index)
        }
        // Changes from outside, such as midnight or the return to today.
        .onChange(of: calendar.selectedDay) { _, day in
            let index = DayIndex.index(of: day)
            if index != centered { move(to: index) }
        }
    }

    private func move(to index: Int) {
        withAnimation(.smooth(duration: 0.35)) { centered = min(max(index, days.lowerBound), days.upperBound) }
    }

    private func cell(_ index: Int) -> some View {
        let day = DayIndex.date(at: index), isToday = day == calendar.today, isSelected = index == centered
        return Button { move(to: index) } label: {
            VStack(spacing: 2) {
                Text(day, format: .dateTime.weekday(.narrow))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                Text(day, format: .dateTime.day())
                    .font(.system(size: 12, weight: isToday || isSelected ? .bold : .regular))
                    .frame(width: 24, height: 24)
                    .background(isToday ? Color.blue : .white.opacity(isSelected ? 0.2 : 0), in: .circle)
                    .overlay { Circle().strokeBorder(.white.opacity(isToday && isSelected ? 0.7 : 0), lineWidth: 1.5) }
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
        Button { move(to: (centered ?? DayIndex.index(of: calendar.selectedDay)) + offset) } label: {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 16, height: 34).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
