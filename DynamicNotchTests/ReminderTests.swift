import AppKit
import EventKit
import Foundation
import Testing
@testable import DynamicNotch

/// Every test runs on Wednesday 2026-12-23 at 10:00 in Budapest.
private enum Clock {
    static let calendar = calendar("Europe/Budapest")
    static let now = date("2026-12-23 10:00")

    static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// "2026-12-23" or "2026-12-23 10:00".
    static func date(_ text: String, in calendar: Calendar = calendar) -> Date {
        let parts = text.split { "- :".contains($0) }.compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                  hour: parts.count > 3 ? parts[3] : 0, minute: parts.count > 3 ? parts[4] : 0))!
    }
}

struct Phrase: Sendable, CustomTestStringConvertible {
    let text: String
    let title: String
    /// Nil for no date, "yyyy-MM-dd" for a day, "yyyy-MM-dd HH:mm" for a time.
    let due: String?
    var testDescription: String { text }

    init(_ text: String, _ title: String, _ due: String?) { (self.text, self.title, self.due) = (text, title, due) }
}

private func check(_ phrase: Phrase, now: Date = Clock.now, sourceLocation: SourceLocation = #_sourceLocation) {
    let result = ReminderParser.parse(phrase.text, now: now, calendar: Clock.calendar)
    #expect(result.title == phrase.title, sourceLocation: sourceLocation)
    #expect(result.due == phrase.due.map { Clock.date($0) }, sourceLocation: sourceLocation)
    #expect(result.hasTime == ((phrase.due?.count ?? 0) > 10), sourceLocation: sourceLocation)
}

struct HungarianReminderParserTests {
    @Test(arguments: [
        Phrase("holnap 9 fogorvos", "fogorvos", "2026-12-24 09:00"),
        Phrase("fogorvos holnap 9-kor", "fogorvos", "2026-12-24 09:00"),
        Phrase("ma este 8 mosás", "mosás", "2026-12-23 20:00"),
        Phrase("pénteken 14:30 meeting Annával", "meeting Annával", "2026-12-25 14:30"),
        Phrase("jövő kedden leadás", "leadás", "2026-12-29"),
        Phrase("leadás a jövő héten", "leadás", "2026-12-28"),
        Phrase("jövő héten csütörtökön riport", "riport", "2026-12-31"),
        Phrase("3 nap múlva csomag", "csomag", "2026-12-26"),
        Phrase("csomag 3 nap múlva 9-kor", "csomag", "2026-12-26 09:00"),
        Phrase("egy hét múlva riport", "riport", "2026-12-30"),
        Phrase("2 óra múlva hívd anyát", "hívd anyát", "2026-12-23 12:00"),
        Phrase("fél óra múlva tészta", "tészta", "2026-12-23 10:30"),
        Phrase("20 perc múlva pizza", "pizza", "2026-12-23 10:20"),
        Phrase("január 5 számla", "számla", "2027-01-05"),
        Phrase("számla január 5-én", "számla", "2027-01-05"),
        Phrase("december 31-én 23:59 pezsgő", "pezsgő", "2026-12-31 23:59"),
        Phrase("holnap reggel futás", "futás", "2026-12-24"),
        Phrase("péntek este buli", "buli", "2026-12-25"),
        Phrase("csütörtökön takarítás", "takarítás", "2026-12-24"),
        Phrase("vasárnap ebéd anyunál", "ebéd anyunál", "2026-12-27"),
        Phrase("hétfőn reggel 8 standup", "standup", "2026-12-28 08:00"),
        Phrase("szombaton délben piac", "piac", "2026-12-26 12:00"),
        Phrase("holnap 9 órakor megbeszélés", "megbeszélés", "2026-12-24 09:00"),
        Phrase("holnap 9 óra edzés", "edzés", "2026-12-24 09:00"),
        Phrase("leadni ma 5-ig", "leadni", "2026-12-23 17:00"),
        Phrase("8 holnap gyógyszer", "gyógyszer", "2026-12-24 08:00"),
        Phrase("holnap 9.30-kor posta", "posta", "2026-12-24 09:30"),
        Phrase("fogorvos, holnap 9-kor", "fogorvos", "2026-12-24 09:00"),
        Phrase("Fogorvos HOLNAP 9-kor.", "Fogorvos", "2026-12-24 09:00"),
        Phrase("holnap délután fél 3 kávé", "kávé", "2026-12-24 14:30"),
        Phrase("2027. január 5. útlevél", "útlevél", "2027-01-05"),
        Phrase("január 5 2000 forint befizetés", "2000 forint befizetés", "2027-01-05"),
    ])
    func parses(_ phrase: Phrase) { check(phrase) }

    @Test(arguments: [
        Phrase("fogorvos pentek 10-kor", "fogorvos", "2026-12-25 10:00"),
        Phrase("holnaputan bevasarlas", "bevasarlas", "2026-12-25"),
        Phrase("holnapután 18:00 vacsora", "vacsora", "2026-12-25 18:00"),
        Phrase("jovo kedden leadas", "leadas", "2026-12-29"),
        Phrase("fel 9 reggeli", "reggeli", "2026-12-23 20:30"),
        Phrase("haromnegyed 5 edzes", "edzes", "2026-12-23 16:45"),
        Phrase("delutan 3 hivas", "hivas", "2026-12-23 15:00"),
    ])
    func worksWithoutAccents(_ phrase: Phrase) { check(phrase) }

    /// A time without a day is the next time the clock shows it. Spoken hours up to 12 mean either half of the day.
    @Test(arguments: [
        Phrase("fél 9 reggeli", "reggeli", "2026-12-23 20:30"),
        Phrase("háromnegyed 5 edzés", "edzés", "2026-12-23 16:45"),
        Phrase("negyed 8 vacsora", "vacsora", "2026-12-23 19:15"),
        Phrase("9-kor film", "film", "2026-12-23 21:00"),
        Phrase("11-kor ebéd", "ebéd", "2026-12-23 11:00"),
        Phrase("délután 3 hívás", "hívás", "2026-12-23 15:00"),
        Phrase("este 9 film", "film", "2026-12-23 21:00"),
        Phrase("reggel 8 futás", "futás", "2026-12-24 08:00"),
        Phrase("este 12 pezsgő", "pezsgő", "2026-12-24 00:00"),
        // Written as a clock shows it, a time is read on the 24 hour clock.
        Phrase("meeting 9:30", "meeting", "2026-12-24 09:30"),
        Phrase("meeting 14:30", "meeting", "2026-12-23 14:30"),
    ])
    func timeWithoutADayIsTheNextOne(_ phrase: Phrase) { check(phrase) }

    /// With a day, spoken hours 1 to 6 are afternoon hours and 7 to 12 are as written.
    /// With "ma", an hour that has passed means its evening reading.
    @Test(arguments: [
        Phrase("holnap 3 fodrász", "fodrász", "2026-12-24 15:00"),
        Phrase("holnap 7 futás", "futás", "2026-12-24 07:00"),
        Phrase("holnap negyed 8 indulás", "indulás", "2026-12-24 07:15"),
        Phrase("holnap 06:30 repülő", "repülő", "2026-12-24 06:30"),
        Phrase("holnap hajnalban 5 repülő", "repülő", "2026-12-24 05:00"),
        Phrase("ma 3 posta", "posta", "2026-12-23 15:00"),
        Phrase("ma 9 jóga", "jóga", "2026-12-23 21:00"),
        Phrase("ma éjjel 2 mentés", "mentés", "2026-12-24 02:00"),
        Phrase("ma reggel 9 jelentés", "jelentés", "2026-12-23 09:00"),
    ])
    func spokenHoursWithADay(_ phrase: Phrase) { check(phrase) }

    @Test func aWeekdayNamedOnThatDayIsNextWeek() {
        check(Phrase("szerdán jelentés", "jelentés", "2026-12-30"))
        check(Phrase("most szerdán jelentés", "jelentés", "2026-12-23"))
    }

    @Test(arguments: [
        "vegyél 3 tojást", "iPhone 17 tok", "9. fejezet elolvasása", "fél kiló kenyér", "vedd fel 5 embert",
        "este mosás", "pénteki meeting jegyzet", "9 óra alvás kell", "számolj 5-ig", "február 30 teszt", "már 5 napja esik",
    ])
    func leavesOtherNumbersAlone(_ text: String) { check(Phrase(text, text, nil)) }

    @Test(arguments: [
        Phrase("holnap 9. fejezet", "9. fejezet", "2026-12-24"),
        Phrase("iPhone 17 holnap", "iPhone 17", "2026-12-24"),
        Phrase("holnap 2 kg krumpli", "2 kg krumpli", "2026-12-24"),
        Phrase("holnap 30 fekvőtámasz", "30 fekvőtámasz", "2026-12-24"),
        Phrase("holnap vegyél 3 tojást", "vegyél 3 tojást", "2026-12-24"),
        Phrase("holnap 10 000 forint utalás", "10 000 forint utalás", "2026-12-24"),
    ])
    func keepsNumbersThatAreNotTimes(_ phrase: Phrase) { check(phrase) }

    /// Late in the day: without a day the time rolls to tomorrow, "ma" stays today even if both readings have passed.
    @Test func hoursThatHavePassed() {
        let evening = Clock.date("2026-12-23 22:00")
        check(Phrase("fél 9 reggeli", "reggeli", "2026-12-24 08:30"), now: evening)
        check(Phrase("ma 9 jóga", "jóga", "2026-12-23 09:00"), now: evening)
    }

    @Test func halfIsNotTheVerbParticle() {
        check(Phrase("hívd fel 9-kor apát", "hívd fel apát", "2026-12-23 21:00"))
        check(Phrase("hivd fel 9-kor apat", "hivd fel apat", "2026-12-23 21:00"))
    }
}

struct EnglishReminderParserTests {
    @Test(arguments: [
        Phrase("dentist tomorrow at 9", "dentist", "2026-12-24 09:00"),
        Phrase("movie tonight 8pm", "movie", "2026-12-23 20:00"),
        Phrase("next friday 2:30 pm demo", "demo", "2027-01-01 14:30"),
        Phrase("in 2 hours call mum", "call mum", "2026-12-23 12:00"),
        Phrase("in 3 days renew domain", "renew domain", "2026-12-26"),
        Phrase("call in half an hour", "call", "2026-12-23 10:30"),
        Phrase("water plants in a week", "water plants", "2026-12-30"),
        Phrase("call mum on friday", "call mum", "2026-12-25"),
        Phrase("report by monday", "report", "2026-12-28"),
        Phrase("lunch today at noon", "lunch", "2026-12-23 12:00"),
        Phrase("standup tomorrow morning", "standup", "2026-12-24"),
        Phrase("gym at 6", "gym", "2026-12-23 18:00"),
        Phrase("at 3pm send invoice", "send invoice", "2026-12-23 15:00"),
        Phrase("send invoice @ 3 p.m.", "send invoice", "2026-12-23 15:00"),
        Phrase("pay rent january 1st", "pay rent", "2027-01-01"),
        Phrase("5th of january taxes", "taxes", "2027-01-05"),
        Phrase("passport May 5", "passport", "2027-05-05"),
        Phrase("flight 2027-01-10 06:00", "flight", "2027-01-10 06:00"),
        Phrase("half past 8 coffee", "coffee", "2026-12-23 20:30"),
        Phrase("quarter to 5 school run", "school run", "2026-12-23 16:45"),
        Phrase("dinner this evening at 7", "dinner", "2026-12-23 19:00"),
        Phrase("take pills 9 in the evening", "take pills", "2026-12-23 21:00"),
        Phrase("the day after tomorrow haircut", "haircut", "2026-12-25"),
        Phrase("Call Anna TOMORROW at 9", "Call Anna", "2026-12-24 09:00"),
        Phrase("tomorrow buy 2 tickets", "buy 2 tickets", "2026-12-24"),
        Phrase("backup at midnight", "backup", "2026-12-24 00:00"),
    ])
    func parses(_ phrase: Phrase) { check(phrase) }

    @Test(arguments: ["pay at 5 euros each", "buy 2 tickets", "you may go", "buy sun cream", "read chapter 9", "book a table for 4", "I am 30"])
    func leavesPlainTextAlone(_ text: String) { check(Phrase(text, text, nil)) }
}

struct ReminderParserEdgeTests {
    @Test(arguments: [
        Phrase("every monday standup", "every monday standup", nil),
        Phrase("standup every monday at 9", "standup every monday at 9", nil),
        Phrase("minden nap 9-kor gyógyszer", "minden nap 9-kor gyógyszer", nil),
        Phrase("last friday notes", "last friday notes", nil),
        Phrase("send last friday notes tomorrow", "send last friday notes", "2026-12-24"),
        Phrase("fogorvos holnap du. 3", "fogorvos", "2026-12-24 15:00"),
        Phrase("holnap de. 9 fogorvos", "fogorvos", "2026-12-24 09:00"),
        Phrase("fogorvos holnap de korán", "fogorvos de korán", "2026-12-24"),
    ]) func repeatsPastDaysAndShortDayParts(phrase: Phrase) { check(phrase) }

    @Test(arguments: ["holnap", "holnap 9", "tonight 8pm", "jövő kedden", "3 nap múlva", "fél 9"])
    func onlyADateStaysATitle(_ text: String) { check(Phrase(text, text, nil)) }

    @Test func emptyInputHasNoTitle() {
        check(Phrase("", "", nil))
        check(Phrase("  \n ", "", nil))
    }

    @Test func theInjectedTimeZoneDecidesTheDay() {
        let newYork = Clock.calendar("America/New_York")
        let result = ReminderParser.parse("dentist tomorrow at 9", now: Clock.now, calendar: newYork)
        #expect(result.due == Clock.date("2026-12-24 09:00", in: newYork))
    }

    @Test func keepsTheWallClockAcrossDaylightSaving() {
        check(Phrase("3 nap múlva 9-kor futás", "futás", "2027-03-29 09:00"), now: Clock.date("2027-03-26 10:00"))
    }
}

// MARK: - Service

/// Stands in for Apple Reminders, so no test reads, writes or asks for the real thing.
@MainActor
private final class FakeReminderStore: ReminderStore {
    var isAuthorized = true
    var grantsAccess = true
    var records: [ReminderRecord] = []
    var failure: (any Error)?
    /// Keeps fetches waiting until the test answers them.
    var holdsFetches = false
    private(set) var pending: [CheckedContinuation<[ReminderRecord]?, Never>] = []
    private(set) var accessRequests = 0
    private(set) var fetches = 0
    private(set) var saves: [String] = []
    private(set) var added: [(title: String, due: DateComponents?, alarm: Date?)] = []
    var changeSource: AnyObject { self }

    func requestAccess() async -> Bool {
        accessRequests += 1
        isAuthorized = grantsAccess
        return grantsAccess
    }

    func incomplete(dueBefore end: Date) async -> [ReminderRecord]? {
        fetches += 1
        if holdsFetches { return await withCheckedContinuation { pending.append($0) } }
        return records.filter { !$0.isCompleted }
    }

    func answer(_ index: Int, with records: [ReminderRecord]) { pending[index].resume(returning: records) }

    func reminder(_ id: String) -> ReminderRecord? { records.first { $0.id == id } }

    func setCompleted(_ completed: Bool, _ id: String) throws {
        if let failure { throw failure }
        saves.append("\(id) \(completed)")
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        // Like EventKit, completing a repeating reminder moves it to the next day.
        if completed, records[index].repeats, let day = records[index].due?.day {
            records[index].due?.day = day + 1
        } else {
            records[index].isCompleted = completed
        }
    }

    func add(title: String, due: DateComponents?, alarm: Date?) throws {
        if let failure { throw failure }
        added.append((title, due, alarm))
    }

    func close() {}
}

/// Ends the undo window when the test says so.
@MainActor
private final class Gate {
    private(set) var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async { await withCheckedContinuation { waiting.append($0) } }

    func open() async {
        await until { !waiting.isEmpty }
        waiting.forEach { $0.resume() }
        waiting = []
        await settle()
    }
}

@MainActor private func settle() async { for _ in 0..<50 { await Task.yield() } }

@MainActor private func until(_ condition: () -> Bool) async {
    for _ in 0..<1000 where !condition() { await Task.yield() }
}

private func record(_ id: String, due: (Int, Int)? = nil, day: Int = 23, repeats: Bool = false, zone: String? = nil) -> ReminderRecord {
    var components = DateComponents(year: 2026, month: 12, day: day, hour: due?.0, minute: due?.1)
    components.timeZone = zone.flatMap(TimeZone.init(identifier:))
    return ReminderRecord(id: id, title: id, due: components, list: "Home", repeats: repeats)
}

@MainActor
struct ReminderServiceTests {
    private let store = FakeReminderStore()
    private let gate = Gate()
    private let center = NotificationCenter()
    private let wake = NotificationCenter()

    private func service(_ records: [ReminderRecord] = [], opened: @escaping @MainActor () -> Void = {}) async -> ReminderService {
        store.records = records
        let service = ReminderService(store: store, center: center, wakeCenter: wake, calendar: Clock.calendar,
                                      now: { Clock.now }, undoWindow: { [gate] in await gate.wait() }, openSettings: opened)
        service.start()
        await service.loading?.value
        return service
    }

    private func ids(_ service: ReminderService) -> [String] { service.reminders.map(\.id) }

    private func reload(_ service: ReminderService) async {
        center.post(name: .EKEventStoreChanged, object: store)
        await settle()
        await service.loading?.value
    }

    @Test func startNeverAsksForAccess() async {
        store.isAuthorized = false
        let service = await service([record("a")])
        #expect(!service.isAuthorized && service.reminders.isEmpty)
        #expect(store.accessRequests == 0 && store.fetches == 0)
    }

    @Test func grantedAccessStartsTheService() async {
        store.isAuthorized = false
        var opened = 0
        let service = await service([record("a")]) { opened += 1 }
        await service.requestAccess()
        await service.loading?.value
        #expect(service.isAuthorized && ids(service) == ["a"] && opened == 0)
    }

    @Test func deniedAccessOpensSystemSettings() async {
        store.isAuthorized = false
        store.grantsAccess = false
        var opened = 0
        let service = await service { opened += 1 }
        await service.requestAccess()
        #expect(!service.isAuthorized && opened == 1)
    }

    @Test func listsOverdueThenTimedThenUntimed() async {
        var undated = record("undated")
        undated.due = nil
        let service = await service([
            record("untimed"), record("noon", due: (12, 0)), record("yesterday", day: 22), record("tomorrow", day: 24),
            record("early", due: (8, 0)), record("last week", due: (18, 0), day: 16), undated,
        ])
        #expect(ids(service) == ["last week", "yesterday", "early", "noon", "untimed"])
    }

    @Test func hasTimeComesFromTheComponents() async throws {
        let service = await service([record("midnight", due: (0, 0)), record("day")])
        let midnight = try #require(service.reminders.first { $0.id == "midnight" })
        let day = try #require(service.reminders.first { $0.id == "day" })
        #expect(midnight.hasTime && !day.hasTime)
        #expect(midnight.due == Clock.date("2026-12-23") && day.due == Clock.date("2026-12-23"))
        #expect(midnight.list == "Home" && !midnight.isCompleted)
    }

    /// A time zone moves a timed reminder. A floating one, and a day, stay where they are read.
    @Test func timeZonesCount() async {
        var wholeDay = record("whole day", zone: "Pacific/Auckland")
        wholeDay.due?.hour = nil
        let service = await service([
            record("tonight in New York", due: (18, 0), zone: "America/New_York"),
            record("tomorrow in Tokyo, today here", due: (3, 0), day: 24, zone: "Asia/Tokyo"),
            record("floating", due: (23, 30)), wholeDay,
        ])
        #expect(ids(service) == ["tomorrow in Tokyo, today here", "floating", "whole day"])
        #expect(service.reminders.first?.due == Clock.date("2026-12-23 19:00"))
    }

    @Test func refreshesOnStoreChangeDayChangeAndWake() async {
        let service = await service([record("a")])
        service.start()
        #expect(store.fetches == 1)
        for (center, name) in [(center, Notification.Name.EKEventStoreChanged), (center, .NSCalendarDayChanged),
                               (wake, NSWorkspace.didWakeNotification)] {
            let before = store.fetches
            center.post(name: name, object: name == .EKEventStoreChanged ? store : nil)
            await until { store.fetches > before }
            await settle()
            #expect(store.fetches == before + 1, "\(name.rawValue)")
        }
        service.stop()
        service.stop()
        let after = store.fetches
        center.post(name: .EKEventStoreChanged, object: store)
        await settle()
        #expect(store.fetches == after && service.reminders.isEmpty)
    }

    @Test func aSlowOlderFetchDoesNotOverwriteANewerOne() async {
        let service = await service()
        store.holdsFetches = true
        service.refresh()
        await until { store.pending.count == 1 }
        service.refresh()
        await until { store.pending.count == 2 }
        store.answer(1, with: [record("new")])
        await settle()
        store.answer(0, with: [record("old")])
        await settle()
        #expect(ids(service) == ["new"])
    }

    @Test func aCompletedReminderStaysForAMoment() async {
        let service = await service([record("a", due: (9, 0)), record("b")])
        service.setCompleted(true, "a")
        #expect(store.saves == ["a true"])
        #expect(service.reminders.map(\.isCompleted) == [true, false])
        await reload(service)
        #expect(ids(service) == ["a", "b"] && service.reminders[0].isCompleted)
        await gate.open()
        #expect(ids(service) == ["b"])
        await reload(service)
        #expect(ids(service) == ["b"] && store.saves == ["a true"])
    }

    @Test func aCompletionCanBeUndone() async {
        let service = await service([record("a")])
        service.setCompleted(true, "a")
        service.setCompleted(true, "a")
        await reload(service)
        service.setCompleted(false, "a")
        #expect(store.saves == ["a true", "a false"])
        #expect(ids(service) == ["a"] && !service.reminders[0].isCompleted)
        await gate.open()
        await service.loading?.value
        #expect(ids(service) == ["a"] && !service.reminders[0].isCompleted)
    }

    /// Saving would split the series at once, so the save waits for the undo window to close.
    @Test func aRepeatingReminderIsSavedWhenItCanNoLongerBeUndone() async {
        let service = await service([record("a", day: 22, repeats: true)])
        service.setCompleted(true, "a")
        await reload(service)
        #expect(store.saves.isEmpty && service.reminders[0].isCompleted)
        await gate.open()
        await service.loading?.value
        #expect(store.saves == ["a true"])
        // The next one is due today.
        #expect(ids(service) == ["a"] && !service.reminders[0].isCompleted)
    }

    @Test func undoingARepeatingReminderWritesNothing() async {
        let service = await service([record("a", repeats: true)])
        service.setCompleted(true, "a")
        service.setCompleted(false, "a")
        await gate.open()
        #expect(store.saves.isEmpty && ids(service) == ["a"] && !service.reminders[0].isCompleted)
    }

    @Test func aRepeatingReminderCompletedElsewhereIsNotCompletedTwice() async {
        let service = await service([record("a", day: 22, repeats: true)])
        service.setCompleted(true, "a")
        store.records[0].due?.day = 23
        await gate.open()
        #expect(store.saves.isEmpty)
    }

    @Test func stoppingKeepsATickOnARepeatingReminder() async {
        let service = await service([record("a", repeats: true)])
        service.setCompleted(true, "a")
        service.stop()
        #expect(store.saves == ["a true"])
        await gate.open()
        #expect(store.saves == ["a true"] && service.reminders.isEmpty)
    }

    @Test func aFailedSaveIsReportedUntilTheNextSuccess() async {
        let service = await service([record("a")])
        store.failure = CocoaError(.fileWriteUnknown)
        service.setCompleted(true, "a")
        #expect(service.problem != nil && !service.reminders[0].isCompleted)
        #expect(!service.add("milk") && service.problem != nil)
        store.failure = nil
        service.setCompleted(true, "a")
        #expect(service.problem == nil && service.reminders[0].isCompleted)
    }

    @Test func addsWithAnAlarmWhenATimeWasGiven() async throws {
        let service = await service()
        #expect(service.add("holnap 9 fogorvos"))
        #expect(service.add("számla január 5-én"))
        #expect(service.add("  milk "))
        let added = store.added
        try #require(added.count == 3)
        #expect(added.map(\.title) == ["fogorvos", "számla", "milk"])
        #expect(added[0].alarm == Clock.date("2026-12-24 09:00"))
        let timed = try #require(added[0].due)
        #expect(timed.year == 2026 && timed.month == 12 && timed.day == 24 && timed.hour == 9 && timed.minute == 0)
        #expect(timed.timeZone == Clock.calendar.timeZone && timed.calendar?.identifier == .gregorian)
        let day = try #require(added[1].due)
        #expect(day.year == 2027 && day.day == 5 && day.hour == nil && day.minute == nil && day.timeZone == nil)
        #expect(added[1].alarm == nil && added[2].due == nil && added[2].alarm == nil)
    }

    @Test func refusesAnEmptyTitleOrMissingAccess() async {
        let service = await service()
        #expect(!service.add("   "))
        #expect(service.problem == nil)
        store.isAuthorized = false
        #expect(!service.add("milk"))
        #expect(service.problem != nil && store.added.isEmpty)
    }
}
