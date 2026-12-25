import AppKit
import EventKit

struct CalendarEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: CGColor?
    let meetingURL: URL?
}

enum MeetingLink {
    private static let hosts = ["zoom.us", "zoom.com", "meet.google.com", "teams.microsoft.com", "teams.live.com"]

    static func isMeeting(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// First meeting link in the event's URL, location or notes.
    static func find(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap(\.self) {
            let range = NSRange(text.startIndex..., in: text)
            if let url = detector.matches(in: text, range: range).lazy.compactMap(\.url).first(where: isMeeting) { return url }
        }
        return nil
    }
}

/// EventKit wrapper. Refreshes on store changes, at midnight and after wake.
@MainActor @Observable
final class CalendarService {
    private(set) var events: [CalendarEvent] = []
    private(set) var isAuthorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
    private(set) var today = Calendar.current.startOfDay(for: .now)
    var selectedDay = Calendar.current.startOfDay(for: .now) { didSet { if selectedDay != oldValue { reload() } } }

    @ObservationIgnored var onMeeting: ((CalendarEvent?) -> Void)?
    @ObservationIgnored var announcesMeetings = true { didSet { if announcesMeetings != oldValue { scheduleMeeting() } } }
    @ObservationIgnored private var store: EKEventStore?
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var meetingTask: Task<Void, Never>?

    static let leadTime: TimeInterval = 5 * 60

    func start() {
        isAuthorized = EKEventStore.authorizationStatus(for: .event) == .fullAccess
        guard isAuthorized, tokens.isEmpty else { return }
        let store = EKEventStore()
        self.store = store
        tokens = [(Notification.Name.EKEventStoreChanged, store as Any?), (.NSCalendarDayChanged, nil)].map { name, object in
            NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    func stop() {
        tokens.forEach(NotificationCenter.default.removeObserver)
        tokens = []
        meetingTask?.cancel()
        store = nil
        events = []
        onMeeting?(nil)
    }

    func requestAccess() async {
        let granted = (try? await EKEventStore().requestFullAccessToEvents()) ?? false
        if granted { start() } else { NSWorkspace.shared.open(SystemSettingsPane.calendars.url) }
    }

    func refresh() {
        let day = Calendar.current.startOfDay(for: .now)
        if day != today {
            if selectedDay == today { selectedDay = day }
            today = day
        }
        reload()
        scheduleMeeting()
    }

    var week: [Date] { Self.week(containing: selectedDay) }

    nonisolated static func week(containing day: Date, calendar: Calendar = .current) -> [Date] {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: day)?.start else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func moveWeek(by value: Int) {
        selectedDay = Calendar.current.date(byAdding: .weekOfYear, value: value, to: selectedDay) ?? selectedDay
    }

    /// Paging is temporary: the strip goes back to today when the panel closes.
    func returnToToday() { selectedDay = Calendar.current.startOfDay(for: .now) }

    private func reload() {
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: selectedDay) else { return }
        let new = fetch(from: selectedDay, to: end).sorted {
            $0.isAllDay != $1.isAllDay ? $0.isAllDay : $0.start < $1.start
        }
        if new != events { events = new }
    }

    private func fetch(from start: Date, to end: Date) -> [CalendarEvent] {
        guard let store else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { $0.status != .canceled }
            .map { event in
                CalendarEvent(
                    id: "\(event.eventIdentifier ?? event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)",
                    title: event.title ?? "Untitled", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                    color: event.calendar?.cgColor,
                    meetingURL: MeetingLink.find(in: [event.url?.absoluteString, event.location, event.notes]))
            }
    }

    /// One sleep until the next relevant moment: five minutes before, then five after the start.
    private func scheduleMeeting() {
        meetingTask?.cancel()
        guard announcesMeetings, store != nil else { onMeeting?(nil); return }
        let now = Date()
        let next = fetch(from: now.addingTimeInterval(-Self.leadTime), to: now.addingTimeInterval(24 * 3600))
            .filter { !$0.isAllDay && $0.meetingURL != nil && $0.start.addingTimeInterval(Self.leadTime) > now }
            .min { $0.start < $1.start }
        guard let next else { onMeeting?(nil); return }
        let announce = next.start.addingTimeInterval(-Self.leadTime)
        let isDue = announce <= now
        onMeeting?(isDue ? next : nil)
        let wake = isDue ? next.start.addingTimeInterval(Self.leadTime) : announce
        meetingTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, wake.timeIntervalSince(now) + 0.5)))
            if !Task.isCancelled { self?.scheduleMeeting() }
        }
    }

    #if DEBUG
    func loadPreview(_ preview: [CalendarEvent]) { isAuthorized = true; events = preview }
    #endif
}
