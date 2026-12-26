import EventKit

/// A reminder as the store hands it over: plain values, because `EKReminder` must not cross actors.
struct ReminderRecord: Equatable, Sendable {
    let id: String
    var title: String
    var due: DateComponents?
    var list = ""
    var color: CGColor?
    var repeats = false
    var isCompleted = false
}

/// What the service needs from Apple Reminders. Tests use a fake, so they never touch real data.
@MainActor
protocol ReminderStore: AnyObject {
    var isAuthorized: Bool { get }
    /// The object of the store's change notifications.
    var changeSource: AnyObject { get }
    /// Shows the system prompt when it was never answered. Nothing else does.
    func requestAccess() async -> Bool
    /// Open reminders due before `end`, or nil when they could not be read.
    func incomplete(dueBefore end: Date) async -> [ReminderRecord]?
    func reminder(_ id: String) -> ReminderRecord?
    func setCompleted(_ completed: Bool, _ id: String) throws
    func add(title: String, due: DateComponents?, alarm: Date?) throws
    /// Lets go of the connection. The next call opens a new one.
    func close()
}

enum ReminderStoreError: LocalizedError {
    case noList, missing

    var errorDescription: String? {
        switch self {
        case .noList: "Choose a default list in Reminders first."
        case .missing: "That reminder no longer exists."
        }
    }
}

final class EventKitReminderStore: ReminderStore {
    private var opened: EKEventStore?

    private var store: EKEventStore {
        if let opened { return opened }
        let store = EKEventStore()
        opened = store
        return store
    }

    var isAuthorized: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }
    var changeSource: AnyObject { store }

    func requestAccess() async -> Bool {
        (try? await EKEventStore().requestFullAccessToReminders()) ?? false
    }

    func incomplete(dueBefore end: Date) async -> [ReminderRecord]? {
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        return await withCheckedContinuation { continuation in
            // Called on a background queue, so it must not inherit the main actor.
            store.fetchReminders(matching: predicate) { @Sendable reminders in
                continuation.resume(returning: reminders?.map { Self.record($0) })
            }
        }
    }

    func reminder(_ id: String) -> ReminderRecord? {
        (store.calendarItem(withIdentifier: id) as? EKReminder).map { Self.record($0) }
    }

    func setCompleted(_ completed: Bool, _ id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw ReminderStoreError.missing }
        reminder.isCompleted = completed
        do {
            try store.save(reminder, commit: true)
        } catch {
            reminder.reset()
            throw error
        }
    }

    func add(title: String, due: DateComponents?, alarm: Date?) throws {
        guard let list = store.defaultCalendarForNewReminders() else { throw ReminderStoreError.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = title
        reminder.dueDateComponents = due
        if let alarm { reminder.addAlarm(EKAlarm(absoluteDate: alarm)) }
        try store.save(reminder, commit: true)
    }

    func close() { opened = nil }

    private nonisolated static func record(_ reminder: EKReminder) -> ReminderRecord {
        ReminderRecord(id: reminder.calendarItemIdentifier, title: reminder.title ?? "Untitled", due: reminder.dueDateComponents,
                       list: reminder.calendar?.title ?? "", color: reminder.calendar?.cgColor,
                       repeats: reminder.hasRecurrenceRules, isCompleted: reminder.isCompleted)
    }
}
