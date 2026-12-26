import Foundation

/// The words of the input and the date and time phrases they can form, in Hungarian and English.
struct ReminderPhrases {
    struct Word {
        let original: String
        /// Lowercased, without the punctuation around it. Accents are kept.
        let exact: String
        /// The same without accents, because people often type without them.
        let plain: String
        let endsWithDot: Bool

        init(_ text: Substring) {
            original = String(text)
            let bare = text.drop { "(\"'„".contains($0) }
            let trimmed = String(bare.reversed().drop { ",;:!?)\"'”".contains($0) }.reversed())
            endsWithDot = trimmed.hasSuffix(".")
            exact = String(trimmed.lowercased().reversed().drop { $0 == "." }.reversed())
            plain = exact.folding(options: .diacriticInsensitive, locale: nil)
        }
    }

    enum DayPart { case am, pm, morning, noon, afternoon, evening, night }
    enum Week { case upcoming, current, next }

    enum Day {
        case offset(Int)
        /// Monday is 0.
        case weekday(Int, Week)
        case date(year: Int?, month: Int, day: Int)
        case nextWeek
        case monthOffset(Int)
    }

    struct Time {
        var hour: Int
        var minute = 0
        /// Said the way people talk, so an hour up to 12 can mean either half of the day.
        var isSpoken: Bool
        var part: DayPart?
    }

    enum Phrase {
        case day(Day, DayPart?)
        case part(DayPart)
        case time(Time)
        /// A number that is a time only next to a day or a part of a day.
        case number(Time)
        case minutesFromNow(Int)
    }

    struct Match {
        let phrase: Phrase
        let words: Range<Int>
    }

    let words: [Word]
    private let hasAccents: Bool

    init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).map(Word.init)
        hasAccents = text.lowercased().folding(options: .diacriticInsensitive, locale: nil) != text.lowercased()
    }

    func matches() -> [Match] {
        var found: [Match] = [], index = 0
        while index < words.count {
            if let (phrase, length) = offset(index) ?? day(index) ?? date(index) ?? time(index) ?? part(index) {
                found.append(Match(phrase: phrase, words: index..<index + length))
                index += length
            } else {
                index += 1
            }
        }
        return found
    }

    private func word(_ index: Int) -> String { words.indices.contains(index) ? words[index].plain : "" }

    // MARK: "in 2 hours", "3 nap múlva"

    private enum Unit { case minute, hour, day, week, month, year }

    private static let units: [String: Unit] = [
        "perc": .minute, "ora": .hour, "nap": .day, "het": .week, "honap": .month, "ev": .year,
        "minute": .minute, "minutes": .minute, "min": .minute, "mins": .minute, "hour": .hour, "hours": .hour, "hr": .hour,
        "hrs": .hour, "day": .day, "days": .day, "week": .week, "weeks": .week, "month": .month, "months": .month,
        "year": .year, "years": .year,
    ]

    private static let amounts: [String: Double] = [
        "a": 1, "an": 1, "egy": 1, "ket": 2, "ketto": 2, "harom": 3, "negy": 4, "ot": 5, "hat": 6, "het": 7,
        "nyolc": 8, "kilenc": 9, "tiz": 10, "tizenot": 15, "husz": 20, "harminc": 30, "one": 1, "two": 2, "three": 3,
        "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "fel": 0.5, "masfel": 1.5, "negyed": 0.25, "haromnegyed": 0.75,
    ]

    private func amount(_ index: Int) -> Double? {
        Self.amounts[word(index)] ?? Double(word(index).replacingOccurrences(of: ",", with: "."))
    }

    private func offset(_ index: Int) -> (Phrase, Int)? {
        if word(index) == "in" {
            if word(index + 1) == "half", ["an", "a"].contains(word(index + 2)), Self.units[word(index + 3)] == .hour {
                return (.minutesFromNow(30), 4)
            }
            guard let amount = amount(index + 1), let unit = Self.units[word(index + 2)],
                  let phrase = offsetPhrase(amount, unit) else { return nil }
            return (phrase, 3)
        }
        if let amount = amount(index), let unit = Self.units[word(index + 1)], word(index + 2) == "mulva",
           let phrase = offsetPhrase(amount, unit) { return (phrase, 3) }
        // "óra múlva" alone means one.
        if let unit = Self.units[word(index)], word(index + 1) == "mulva", let phrase = offsetPhrase(1, unit) { return (phrase, 2) }
        return nil
    }

    private func offsetPhrase(_ amount: Double, _ unit: Unit) -> Phrase? {
        guard amount > 0, amount < 1000 else { return nil }
        if unit == .minute || unit == .hour { return .minutesFromNow(Int(amount * (unit == .hour ? 60 : 1))) }
        guard let count = Int(exactly: amount) else { return nil }
        switch unit {
        case .week: return .day(.offset(count * 7), nil)
        case .month: return .day(.monthOffset(count), nil)
        case .year: return .day(.monthOffset(count * 12), nil)
        default: return .day(.offset(count), nil)
        }
    }

    // MARK: Days

    private static let relativeDays: [String: Int] = [
        "ma": 0, "mara": 0, "today": 0, "holnap": 1, "holnapra": 1, "holnapig": 1, "tomorrow": 1, "tmrw": 1,
        "holnaputan": 2, "holnaputanra": 2,
    ]

    private static let weekdays: [String: Int] = [
        "hetfo": 0, "hetfon": 0, "hetfore": 0, "hetfoig": 0, "monday": 0,
        "kedd": 1, "kedden": 1, "keddre": 1, "keddig": 1, "tuesday": 1,
        "szerda": 2, "szerdan": 2, "szerdara": 2, "szerdaig": 2, "wednesday": 2,
        "csutortok": 3, "csutortokon": 3, "csutortokre": 3, "csutortokig": 3, "thursday": 3,
        "pentek": 4, "penteken": 4, "pentekre": 4, "pentekig": 4, "friday": 4,
        "szombat": 5, "szombaton": 5, "szombatra": 5, "szombatig": 5, "saturday": 5,
        "vasarnap": 6, "vasarnapra": 6, "vasarnapig": 6, "sunday": 6,
    ]

    /// "every monday at 9": one reminder on one date would be wrong, so such a text stays as typed.
    var repeats: Bool {
        words.indices.contains { index in
            guard ["every", "each", "minden"].contains(word(index)) else { return false }
            let next = word(index + 1)
            return Self.weekdays[next] != nil || Self.units[next] != nil || Self.englishParts[next] != nil || Self.hungarianParts[next] != nil
        }
    }

    /// "last friday" is over, so it is no due date.
    private static let notComing: Set<String> = ["last", "past", "mult", "elmult"]

    private func day(_ index: Int) -> (Phrase, Int)? {
        guard !Self.notComing.contains(word(index - 1)) else { return nil }
        let lead = word(index)
        if ["by", "for", "due", "until", "till", "on"].contains(lead), let (phrase, length) = dayItself(index + 1) ?? date(index + 1) {
            // Nobody says "on tomorrow": there "on" belongs to the title, as in "turn the light on tomorrow".
            if lead == "on", case .day(let day, _) = phrase {
                switch day {
                case .weekday, .date: break
                default: return nil
                }
            }
            return (phrase, length + 1)
        }
        return dayItself(index)
    }

    private func dayItself(_ index: Int) -> (Phrase, Int)? {
        let first = word(index)
        let start = first == "the" ? index + 1 : index
        if word(start) == "day", word(start + 1) == "after", word(start + 2) == "tomorrow" {
            return (.day(.offset(2), nil), start + 3 - index)
        }
        if let offset = Self.relativeDays[first] { return (.day(.offset(offset), nil), 1) }
        if first == "tonight" { return (.day(.offset(0), .evening), 1) }
        if first == "this", let part = Self.englishParts[word(index + 1)] { return (.day(.offset(0), part), 2) }
        if let weekday = Self.weekdays[first] { return (.day(.weekday(weekday, .upcoming), nil), 1) }
        if ["this", "most"].contains(first), let weekday = Self.weekdays[word(index + 1)] {
            return (.day(.weekday(weekday, .current), nil), 2)
        }
        // "jövő pénteken", "a jövő héten csütörtökön", "next week"
        let next = ["a", "az"].contains(first) ? index + 1 : index
        guard ["jovo", "kovetkezo", "next"].contains(word(next)) else { return nil }
        let namesWeek = ["het", "heten", "heti", "week"].contains(word(next + 1))
        let after = next + (namesWeek ? 2 : 1)
        if let weekday = Self.weekdays[word(after)] { return (.day(.weekday(weekday, .next), nil), after + 1 - index) }
        if namesWeek { return (.day(.nextWeek, nil), after - index) }
        if ["honap", "honapban", "month"].contains(word(next + 1)) { return (.day(.monthOffset(1), nil), next + 2 - index) }
        return nil
    }

    // MARK: Dates

    private static let months: [String: Int] = [
        "januar": 1, "january": 1, "jan": 1, "februar": 2, "february": 2, "feb": 2, "marcius": 3, "march": 3,
        "aprilis": 4, "april": 4, "apr": 4, "majus": 5, "may": 5, "junius": 6, "june": 6, "jun": 6, "julius": 7,
        "july": 7, "jul": 7, "augusztus": 8, "august": 8, "aug": 8, "szeptember": 9, "september": 9, "szept": 9,
        "sept": 9, "sep": 9, "oktober": 10, "october": 10, "okt": 10, "oct": 10, "november": 11, "nov": 11,
        "december": 12, "dec": 12,
    ]

    /// The abbreviation needs its accent: "mar" is how "már" looks without one.
    private func month(_ index: Int) -> Int? {
        guard words.indices.contains(index) else { return nil }
        return words[index].exact == "márc" ? 3 : Self.months[words[index].plain]
    }

    private func dayNumber(_ index: Int) -> (day: Int, isOrdinal: Bool)? {
        if ["elseje", "elsejen", "elsejeig"].contains(word(index)) { return (1, true) }
        guard let match = word(index).wholeMatch(of: /(\d{1,2})(st|nd|rd|th|\.?-?(?:jen|jei|an|en|ai|ei|ig|re|ra|i))?/),
              let day = Int(match.1) else { return nil }
        return (day, match.2.map { ["st", "nd", "rd", "th"].contains($0) } ?? false)
    }

    private func date(_ index: Int) -> (Phrase, Int)? {
        if let match = word(index).wholeMatch(of: /(\d{4})[-.\/](\d{1,2})[-.\/](\d{1,2})(?:\.?-?(?:an|en|ai|ei|ig|re|ra))?/),
           let year = Int(match.1), let month = Int(match.2), let day = Int(match.3), isDate(month, day) {
            return (.day(.date(year: year, month: month, day: day), nil), 1)
        }
        // "2027. január 5.", the Hungarian order
        if let year = year(index), let month = month(index + 1), let number = dayNumber(index + 2), isDate(month, number.day) {
            return (.day(.date(year: year, month: month, day: number.day), nil), 3)
        }
        // "january the 5th"
        if let month = month(index) {
            let at = word(index + 1) == "the" ? index + 2 : index + 1
            if let number = dayNumber(at), isDate(month, number.day) { return dated(month, number.day, index, at + 1) }
            return nil
        }
        // "5th of january"
        let start = word(index) == "the" ? index + 1 : index
        guard let number = dayNumber(start) else { return nil }
        let hasOf = word(start + 1) == "of"
        let at = start + (hasOf ? 2 : 1)
        guard let month = month(at), isDate(month, number.day) else { return nil }
        // "3 may be enough" and "5 march miles" are not dates without "of" or an ordinal.
        if ["may", "march"].contains(word(at)), !hasOf, !number.isOrdinal { return nil }
        return dated(month, number.day, index, at + 1)
    }

    private func dated(_ month: Int, _ day: Int, _ start: Int, _ end: Int) -> (Phrase, Int) {
        // "január 5 2000 Ft" is an amount, not the year 2000.
        let year = isCounted(end + 1) ? nil : year(end)
        return (.day(.date(year: year, month: month, day: day), nil), end - start + (year == nil ? 0 : 1))
    }

    private func year(_ index: Int) -> Int? {
        guard word(index).count == 4, let year = Int(word(index)), (2000...2100).contains(year) else { return nil }
        return year
    }

    private func isDate(_ month: Int, _ day: Int) -> Bool {
        (1...12).contains(month) && day >= 1 && day <= [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    }

    // MARK: Times

    /// A number before one of these counts something.
    private static let countedWords: Set<String> = [
        "db", "darab", "darabot", "kg", "kilo", "kilot", "dkg", "deka", "g", "l", "liter", "litert", "dl", "ml", "ft",
        "forint", "forintot", "huf", "eur", "euro", "eurot", "euros", "usd", "%", "szazalek", "perc", "percet", "percig", "nap",
        "napot", "het", "hetet", "honap", "ev", "evet", "oras", "perces", "napos", "oldal", "oldalt", "fejezet", "x",
        "ember", "embert", "fo", "km", "m", "cm", "ticket", "tickets", "pcs", "pieces", "lb", "lbs", "percent", "pages",
        "page", "minutes", "minute", "mins", "hours", "hour", "hrs", "days", "day", "weeks", "week", "months", "years",
        "times", "people", "dollars", "pounds", "eggs",
    ]

    /// Verbs that take "fel" as a particle, so "hívd fel 9-kor" is not half past eight.
    private static let particleVerbs: Set<String> = [
        "hivd", "hivjad", "hivjuk", "hivni", "hivja", "hivom", "vedd", "venni", "tedd", "tenni", "ird", "irni", "add",
        "adni", "keltsd", "kelteni", "kelni", "kelj", "toltsd", "tolteni", "rakd", "rakni", "mosd", "nezd", "nezni",
        "vidd", "vinni", "hozd", "hozni", "ebreszd", "szedd", "vagd", "menj", "menni", "kapcsold",
    ]

    private func time(_ index: Int) -> (Phrase, Int)? {
        switch word(index) {
        case "noon", "midday": return (.time(Time(hour: 12, isSpoken: false)), 1)
        case "midnight", "ejfel", "ejfelkor": return (.time(Time(hour: 24, isSpoken: false)), 1)
        case "delben":
            // "délben 12" says the same thing twice.
            return (.time(Time(hour: 12, isSpoken: false)), ["12", "12-kor"].contains(word(index + 1)) ? 2 : 1)
        case "at", "@":
            guard let (phrase, length) = time(index + 1) else { return nil }
            // After "at" a number is a time wherever it stands.
            if case .number(let number) = phrase { return (.time(number), length + 1) }
            return (phrase, length + 1)
        default: return fraction(index) ?? englishFraction(index) ?? clock(index)
        }
    }

    private func isCounted(_ index: Int) -> Bool { Self.countedWords.contains(word(index)) }

    /// "fél 9" is 8:30, "negyed 8" 7:15, "háromnegyed 5" 4:45.
    private func fraction(_ index: Int) -> (Phrase, Int)? {
        let minutes: Int
        switch word(index) {
        case "negyed": minutes = 15
        case "haromnegyed": minutes = 45
        case "fel":
            let isHalf = words[index].exact == "fél" || (!hasAccents && !Self.particleVerbs.contains(word(index - 1)))
            guard isHalf else { return nil }
            minutes = 30
        default: return nil
        }
        guard let match = word(index + 1).wholeMatch(of: /(\d{1,2})(?:-?(kor|re|ra|ig|tol|orakor))?/),
              let named = Int(match.1), (1...12).contains(named) else { return nil }
        var length = 2
        if match.2 == nil {
            if ["kor", "orakor"].contains(word(index + 2)) { length = 3 } else if isCounted(index + 2) { return nil }
        }
        return (.time(Time(hour: named == 1 ? 12 : named - 1, minute: minutes, isSpoken: true)), length)
    }

    private func englishFraction(_ index: Int) -> (Phrase, Int)? {
        let kind = word(index), direction = word(index + 1)
        guard let named = Int(word(index + 2)), (1...12).contains(named) else { return nil }
        let before = named == 1 ? 12 : named - 1
        let time: Time
        switch (kind, direction) {
        case ("half", "past"): time = Time(hour: named, minute: 30, isSpoken: true)
        case ("quarter", "past"): time = Time(hour: named, minute: 15, isSpoken: true)
        case ("quarter", "to"): time = Time(hour: before, minute: 45, isSpoken: true)
        default: return nil
        }
        return (.time(time), 3)
    }

    /// "9", "9-kor", "14:30", "2:30 pm", "8pm", "9 órakor"
    private func clock(_ index: Int) -> (Phrase, Int)? {
        let text = word(index).drop { $0 == "@" }
        let pattern = /(\d{1,2})(?:[:h](\d{2})|\.(\d{2})(?=-?kor))?(am|pm|a\.m|p\.m)?(?:-?(kor|orakor|re|ra|ig|tol))?/
        guard let match = String(text).wholeMatch(of: pattern), let hour = Int(match.1) else { return nil }
        let digits = match.2 ?? match.3
        let minute = digits.flatMap { Int($0) } ?? 0
        guard hour <= 23, minute <= 59 else { return nil }

        var length = 1
        var marker = match.4.map(String.init)
        var isExplicit = digits != nil || match.5 == "kor" || match.5 == "orakor" || word(index).hasPrefix("@")
        if marker == nil, ["am", "pm", "a.m", "p.m"].contains(word(index + 1)) {
            marker = word(index + 1)
            length = 2
        }
        if marker == nil, match.5 == nil {
            switch word(index + length) {
            case "kor", "orakor", "orara", "oratol", "o'clock", "oclock":
                length += 1
                isExplicit = true
            case "ora":
                // "9 óra alvás" counts hours, so "óra" alone needs a day next to it.
                length += 1
            default: break
            }
        }
        var part: DayPart?
        if let marker {
            guard (1...12).contains(hour) else { return nil }
            part = marker.hasPrefix("a") ? .am : .pm
        } else if word(index + length) == "in", word(index + length + 1) == "the", let named = Self.englishParts[word(index + length + 2)] {
            part = named
            length += 3
        }
        isExplicit = isExplicit || part != nil

        // "9. fejezet" is the ninth chapter.
        if !isExplicit, words[index].endsWithDot, index + 1 < words.count { return nil }
        // So is "10 000", a number written in groups.
        if !isExplicit, length == 1, isCounted(index + 1) || Int(word(index + 1)) != nil { return nil }

        let isLiteral = digits != nil || hour == 0 || hour > 12 || match.1.hasPrefix("0")
        let time = Time(hour: hour, minute: minute, isSpoken: !isLiteral, part: part)
        return (isExplicit ? .time(time) : .number(time), length)
    }

    // MARK: Parts of the day

    private static let englishParts: [String: DayPart] = [
        "morning": .morning, "afternoon": .afternoon, "evening": .evening, "night": .night,
    ]

    private static let hungarianParts: [String: DayPart] = [
        "reggel": .morning, "delelott": .morning, "hajnalban": .morning, "delutan": .afternoon, "este": .evening,
        "ejjel": .night,
    ]

    private func part(_ index: Int) -> (Phrase, Int)? {
        // "du. 3", "de. 9". Without its dot "de" means "but".
        if word(index) == "du" { return (.part(.afternoon), 1) }
        if word(index) == "de", words[index].endsWithDot { return (.part(.morning), 1) }
        if let part = Self.hungarianParts[word(index)] ?? Self.englishParts[word(index)] { return (.part(part), 1) }
        if word(index) == "in", word(index + 1) == "the", let part = Self.englishParts[word(index + 2)] { return (.part(part), 3) }
        if word(index) == "at", word(index + 1) == "night" { return (.part(.night), 2) }
        return nil
    }
}
