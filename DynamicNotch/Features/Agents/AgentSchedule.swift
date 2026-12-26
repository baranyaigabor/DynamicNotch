import Foundation

extension AgentTask.Schedule {
    /// The first time strictly after `date`, or nil when there is none.
    func nextRun(after date: Date, calendar: Calendar) -> Date? {
        switch self {
        case .now: nil
        case .once(let when): when > date ? when : nil
        case .daily(let hour, let minute): Self.next(after: date, hour, minute, calendar) { _ in true }
        case .weekdays(let hour, let minute): Self.next(after: date, hour, minute, calendar) { (2...6).contains($0) }
        case .weekly(let weekday, let hour, let minute): Self.next(after: date, hour, minute, calendar) { $0 == weekday }
        }
    }

    /// Goes day by day with one time per day, so an hour that daylight saving repeats cannot run twice.
    private static func next(after date: Date, _ hour: Int, _ minute: Int, _ calendar: Calendar, matching weekday: (Int) -> Bool) -> Date? {
        let today = calendar.startOfDay(for: date)
        for offset in 0...8 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today), weekday(calendar.component(.weekday, from: day)),
                  // A time that daylight saving skips moves to the next one that exists.
                  let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .nextTime),
                  time > date else { continue }
            return time
        }
        return nil
    }
}
