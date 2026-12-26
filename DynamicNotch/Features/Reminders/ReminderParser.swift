import Foundation

/// Splits quick input into a title and a due date. Understands Hungarian and English.
enum ReminderParser {
    struct Result: Equatable, Sendable {
        var title: String
        var due: Date?
        var hasTime = false
    }

    private typealias Phrases = ReminderPhrases

    static func parse(_ text: String, now: Date = .now, calendar: Calendar = .current) -> Result {
        let whole = Result(title: text.trimmingCharacters(in: .whitespacesAndNewlines))
        let phrases = Phrases(text)
        guard !phrases.repeats, let found = read(phrases.matches()) else { return whole }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        guard let due = due(of: found, now: now, calendar: gregorian) else { return whole }

        let rest = phrases.words.indices.filter { index in !found.used.contains { $0.contains(index) } }
        let title = rest.map { phrases.words[$0].original }.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—@|"))
        return title.isEmpty ? whole : Result(title: title, due: due.date, hasTime: due.hasTime)
    }

    // MARK: Which phrases count

    private struct Found {
        var minutes: Int?
        var day: Phrases.Day?
        var time: Phrases.Time?
        var part: Phrases.DayPart?
        /// The words that leave the title.
        var used: [Range<Int>] = []
    }

    private static func read(_ matches: [Phrases.Match]) -> Found? {
        for match in matches {
            if case .minutesFromNow(let minutes) = match.phrase { return Found(minutes: minutes, used: [match.words]) }
        }
        var found = Found()
        var dayMatch: Phrases.Match?, timeMatch: Phrases.Match?, dayPart: Phrases.DayPart?
        if let index = matches.firstIndex(where: { if case .day = $0.phrase { true } else { false } }),
           case .day(let day, let part) = matches[index].phrase {
            (dayMatch, found.day, dayPart) = (matches[index], day, part)
            found.used.append(matches[index].words)
            // "péntek január 8": the date says more than the weekday next to it.
            if index + 1 < matches.count, case .day(let second, _) = matches[index + 1].phrase,
               matches[index + 1].words.lowerBound == matches[index].words.upperBound,
               case .weekday = day, case .date = second {
                found.day = second
                found.used.append(matches[index + 1].words)
            }
        }

        for (index, match) in matches.enumerated() where found.time == nil {
            switch match.phrase {
            case .time(let time): (found.time, timeMatch) = (time, match)
            case .number(let time) where isTime(index, in: matches): (found.time, timeMatch) = (time, match)
            default: continue
            }
            found.used.append(match.words)
        }

        // A part of the day counts only next to the day or the time: "este mosás" stays as typed.
        var attached: Phrases.DayPart?
        for match in matches {
            guard case .part(let part) = match.phrase,
                  [dayMatch, timeMatch].compactMap(\.self).contains(where: { touches($0.words, match.words) }) else { continue }
            attached = attached ?? part
            found.used.append(match.words)
        }
        found.part = found.time?.part ?? attached ?? dayPart
        return found.day == nil && found.time == nil ? nil : found
    }

    private static func touches(_ a: Range<Int>, _ b: Range<Int>) -> Bool { a.upperBound == b.lowerBound || b.upperBound == a.lowerBound }

    /// A bare number is a time right after a day or a part of one. In front of it only when it opens
    /// the text, so "iPhone 17 holnap" keeps its number.
    private static func isTime(_ index: Int, in matches: [Phrases.Match]) -> Bool {
        func isAnchor(_ other: Int) -> Bool {
            guard matches.indices.contains(other), touches(matches[index].words, matches[other].words) else { return false }
            switch matches[other].phrase {
            case .day, .part: return true
            default: return false
            }
        }
        if isAnchor(index - 1) { return true }
        return isAnchor(index + 1) && matches[index].words.lowerBound == 0
    }

    // MARK: The date

    private static func due(of found: Found, now: Date, calendar: Calendar) -> (date: Date, hasTime: Bool)? {
        if let minutes = found.minutes {
            let later = now.addingTimeInterval(TimeInterval(minutes * 60))
            return (calendar.dateInterval(of: .minute, for: later)?.start ?? later, true)
        }
        let today = calendar.startOfDay(for: now)
        let day = found.day.flatMap { date(of: $0, today: today, calendar: calendar) }
        if found.day != nil, day == nil { return nil }
        guard let time = found.time else { return day.map { ($0, false) } }

        let hours = hours(of: time, part: found.part)
        if let day {
            guard var moment = moment(day, hours[0], time.minute, calendar) else { return nil }
            if day == today, moment <= now {
                if let later = hours.dropFirst().compactMap({ self.moment(day, $0, time.minute, calendar) }).first(where: { $0 > now }) {
                    moment = later
                } else if found.part == .night, hours[0] < 8 {
                    // "ma éjjel 2" said during the day is the coming night.
                    moment = calendar.date(byAdding: .day, value: 1, to: moment) ?? moment
                }
            }
            return (moment, true)
        }
        let coming = [0, 1].flatMap { offset in
            hours.compactMap { hour in
                calendar.date(byAdding: .day, value: offset, to: today).flatMap { moment($0, hour, time.minute, calendar) }
            }
        }
        return coming.filter { $0 > now }.min().map { ($0, true) }
    }

    /// The hours of a 24 hour clock a time can mean, the likelier one on a named day first.
    private static func hours(of time: Phrases.Time, part: Phrases.DayPart?) -> [Int] {
        let hour = time.hour
        if let part, hour <= 12 {
            switch part {
            case .am: return [hour % 12]
            case .pm: return [hour % 12 + 12]
            case .morning: return [hour]
            case .noon, .afternoon: return [hour < 12 ? hour + 12 : hour]
            // Past midnight counts into the next day: "este 12", "tonight at 1".
            case .evening: return [hour == 12 ? 24 : hour < 5 ? hour + 24 : hour + 12]
            case .night: return [hour == 12 ? 24 : hour >= 8 ? hour + 12 : hour]
            }
        }
        guard time.isSpoken else { return [hour] }
        if hour == 12 { return [12, 24] }
        return hour <= 6 ? [hour + 12, hour] : [hour, hour + 12]
    }

    private static func moment(_ day: Date, _ hour: Int, _ minute: Int, _ calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: hour / 24, to: day)
            .flatMap { calendar.date(bySettingHour: hour % 24, minute: minute, second: 0, of: $0) }
    }

    private static func date(of day: Phrases.Day, today: Date, calendar: Calendar) -> Date? {
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        func later(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: today) }
        switch day {
        case .offset(let days): return later(days)
        case .monthOffset(let months): return calendar.date(byAdding: .month, value: months, to: today)
        case .nextWeek: return later(7 - weekday)
        case .weekday(let named, let week):
            let ahead = (named - weekday + 7) % 7
            switch week {
            case .upcoming: return later(ahead == 0 ? 7 : ahead)
            case .current: return later(ahead)
            case .next: return later(7 - weekday + named)
            }
        case .date(let year, let month, let number):
            let thisYear = calendar.component(.year, from: today)
            // Without a year it is the next such date, which for 29 February can be years away.
            for candidate in year.map({ $0...$0 }) ?? thisYear...thisYear + 8 {
                let components = DateComponents(year: candidate, month: month, day: number)
                guard let date = calendar.date(from: components), calendar.component(.day, from: date) == number,
                      year != nil || date >= today else { continue }
                return date
            }
            return nil
        }
    }
}
