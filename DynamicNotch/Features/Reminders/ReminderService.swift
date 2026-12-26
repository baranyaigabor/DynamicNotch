import AppKit
import EventKit

struct ReminderItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let due: Date?
    /// False when the reminder is only due on a day.
    let hasTime: Bool
    let list: String
    let color: CGColor?
    var isCompleted = false
}

/// Overdue and today's reminders from Apple Reminders.
@MainActor @Observable
final class ReminderService {
    /// Overdue first, then today by time, then today without a time.
    private(set) var reminders: [ReminderItem] = []
    private(set) var isAuthorized: Bool
    /// A readable reason when the last change could not be saved.
    private(set) var problem: String?

    @ObservationIgnored private let store: any ReminderStore
    @ObservationIgnored private let center: NotificationCenter
    @ObservationIgnored private let wakeCenter: NotificationCenter
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let undoWindow: @MainActor () async -> Void
    @ObservationIgnored private let openSettings: @MainActor () -> Void
    @ObservationIgnored private var tokens: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// The latest fetch.
    @ObservationIgnored private var records: [ReminderRecord] = []
    /// Ticked a moment ago: shown as done until the undo window closes.
    @ObservationIgnored private var ticked: [ReminderItem.ID: Tick] = [:]
    /// Counts fetches, so a slow one cannot overwrite a newer one.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private(set) var loading: Task<Void, Never>?

    private struct Tick {
        let record: ReminderRecord
        let expiry: Task<Void, Never>
    }

    init(store: any ReminderStore = EventKitReminderStore(),
         center: NotificationCenter = .default,
         wakeCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
         calendar: Calendar = .autoupdatingCurrent,
         now: @escaping () -> Date = { .now },
         undoWindow: @escaping @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(3)) },
         openSettings: @escaping @MainActor () -> Void = { NSWorkspace.shared.open(SystemSettingsPane.reminders.url) }) {
        self.store = store
        self.center = center
        self.wakeCenter = wakeCenter
        self.calendar = calendar
        self.now = now
        self.undoWindow = undoWindow
        self.openSettings = openSettings
        isAuthorized = store.isAuthorized
    }

    /// Never asks for access: only `requestAccess` does.
    func start() {
        isAuthorized = store.isAuthorized
        guard isAuthorized else {
            if !tokens.isEmpty { stop() }
            return
        }
        guard tokens.isEmpty else { return }
        let watched: [(NotificationCenter, Notification.Name, AnyObject?)] = [
            (center, .EKEventStoreChanged, store.changeSource), (center, .NSCalendarDayChanged, nil),
            (center, .NSSystemTimeZoneDidChange, nil), (wakeCenter, NSWorkspace.didWakeNotification, nil),
        ]
        tokens = watched.map { center, name, object in
            (center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            })
        }
        refresh()
    }

    func stop() {
        for tick in ticked.values {
            tick.expiry.cancel()
            // Still unsaved, and the user did tick it.
            if tick.record.repeats { commit(tick.record) }
        }
        ticked = [:]
        tokens.forEach { $0.center.removeObserver($0.token) }
        tokens = []
        generation += 1
        records = []
        store.close()
        reminders = []
        problem = nil
    }

    func requestAccess() async {
        guard await store.requestAccess() else { return openSettings() }
        start()
    }

    func refresh() {
        guard !tokens.isEmpty,
              // Some days of margin, because a due date in another time zone is filtered here, not by the store.
              let end = calendar.date(byAdding: .day, value: 3, to: calendar.startOfDay(for: now())) else { return }
        generation += 1
        let wanted = generation
        loading = Task { [weak self, store] in
            let found = await store.incomplete(dueBefore: end)
            guard let self, wanted == generation, let found else { return }
            records = found
            publish()
        }
    }

    /// "holnap 9 fogorvos" or "dentist tomorrow at 9". Returns false when nothing was saved.
    @discardableResult func add(_ text: String) -> Bool {
        let parsed = ReminderParser.parse(text, now: now(), calendar: calendar)
        guard !parsed.title.isEmpty else { return false }
        guard store.isAuthorized else {
            problem = "Allow access to Reminders first."
            return false
        }
        let due = parsed.due.map { components($0, hasTime: parsed.hasTime) }
        guard save({ try store.add(title: parsed.title, due: due, alarm: parsed.hasTime ? parsed.due : nil) }) else { return false }
        refresh()
        return true
    }

    /// A completed reminder stays visible for a moment, so it can be undone.
    func setCompleted(_ completed: Bool, _ id: ReminderItem.ID) {
        completed ? tick(id) : untick(id)
    }

    // MARK: Completing

    private func tick(_ id: ReminderItem.ID) {
        guard ticked[id] == nil, let record = records.first(where: { $0.id == id }) else { return }
        // Completing a repeating reminder moves it on and splits off a finished copy. Undoing that would
        // mean deleting and rewriting, so it is saved only once it can no longer be undone.
        guard record.repeats || save({ try store.setCompleted(true, id) }) else { return }
        ticked[id] = Tick(record: record, expiry: Task { [weak self, undoWindow] in
            await undoWindow()
            if !Task.isCancelled { self?.expire(id) }
        })
        publish()
        // Also outdates fetches that started before the save.
        if !record.repeats { refresh() }
    }

    private func untick(_ id: ReminderItem.ID) {
        guard let tick = ticked[id] else { return }
        guard tick.record.repeats || save({ try store.setCompleted(false, id) }) else { return }
        tick.expiry.cancel()
        ticked[id] = nil
        if !records.contains(where: { $0.id == id }) { records.append(tick.record) }
        publish()
        if !tick.record.repeats { refresh() }
    }

    private func expire(_ id: ReminderItem.ID) {
        guard let tick = ticked.removeValue(forKey: id) else { return }
        if tick.record.repeats { commit(tick.record) }
        records.removeAll { $0.id == id }
        publish()
        refresh()
    }

    /// Saves only the occurrence that was ticked: if it was completed elsewhere meanwhile, the next one stays.
    private func commit(_ record: ReminderRecord) {
        func moment(_ due: DateComponents?) -> [Int?] { [due?.year, due?.month, due?.day, due?.hour, due?.minute] }
        guard let current = store.reminder(record.id), !current.isCompleted, moment(current.due) == moment(record.due) else { return }
        _ = save { try store.setCompleted(true, record.id) }
    }

    private func save(_ change: () throws -> Void) -> Bool {
        do {
            try change()
            problem = nil
            return true
        } catch {
            problem = (error as? ReminderStoreError)?.errorDescription ?? "Reminders could not save that change."
            return false
        }
    }

    // MARK: The list

    private func publish() {
        let today = calendar.startOfDay(for: now())
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return }
        let open = records.filter { ticked[$0.id] == nil }.compactMap { item($0, completed: false) }
        let done = ticked.values.compactMap { item($0.record, completed: true) }
        func rank(_ item: ReminderItem, _ due: Date) -> Int { due < today ? 0 : item.hasTime ? 1 : 2 }
        let list = (open + done)
            .compactMap { item in item.due.map { (rank: rank(item, $0), due: $0, item: item) } }
            .filter { $0.due < tomorrow }
            .sorted { ($0.rank, $0.due, $0.item.title, $0.item.id) < ($1.rank, $1.due, $1.item.title, $1.item.id) }
            .map(\.item)
        if list != reminders { reminders = list }
    }

    /// A timed reminder is a moment, in its own time zone if it has one. A day is that day wherever one is.
    private func item(_ record: ReminderRecord, completed: Bool) -> ReminderItem? {
        guard let due = record.due else { return nil }
        let hasTime = due.hour != nil
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = (hasTime ? due.timeZone : nil) ?? calendar.timeZone
        let parts = DateComponents(year: due.year, month: due.month, day: due.day, hour: due.hour, minute: due.minute)
        guard let date = gregorian.date(from: parts) else { return nil }
        return ReminderItem(id: record.id, title: record.title, due: date, hasTime: hasTime,
                            list: record.list, color: record.color, isCompleted: completed)
    }

    private func components(_ date: Date, hasTime: Bool) -> DateComponents {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: calendar.timeZone.identifier) ?? calendar.timeZone
        var components = gregorian.dateComponents(hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: date)
        components.calendar = gregorian
        // No time zone makes a date float, which is what a day without a time is.
        components.timeZone = hasTime ? gregorian.timeZone : nil
        return components
    }

    #if DEBUG
    func loadPreview(_ preview: [ReminderItem]) { isAuthorized = true; reminders = preview }
    #endif
}
