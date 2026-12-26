import Foundation

/// The official command line tools a task can be handed to. Each keeps its own sign-in.
enum AgentProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case claude, codex, antigravity, t3code
    var id: Self { self }
    var title: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        case .t3code: "T3 Code"
        }
    }
}

enum AgentAvailability: Equatable, Sendable { case checking, ready, missing, signedOut }

struct AgentTask: Identifiable, Codable, Equatable, Sendable {
    /// Hours and minutes are local wall clock time, so a daily task keeps its hour across time zones and DST.
    enum Schedule: Codable, Equatable, Sendable {
        case now
        case once(Date)
        case daily(hour: Int, minute: Int)
        case weekdays(hour: Int, minute: Int)
        /// 1 is Sunday, as in `Calendar`.
        case weekly(weekday: Int, hour: Int, minute: Int)
    }

    enum Status: String, Codable, Sendable { case waiting, running, done, failed, stopped }

    var id = UUID()
    var prompt: String
    var provider: AgentProvider
    var schedule: Schedule = .now
    /// Where the agent works. Without one it gets an empty scratch folder.
    var folder: URL?
    /// Off: the agent may change nothing.
    var mayEdit = false
    var createdAt = Date.now

    var status: Status = .waiting
    var nextRun: Date?
    var startedAt: Date?
    var finishedAt: Date?
    /// The answer, or a readable reason when the task failed.
    var result: String?
    /// A result nobody has looked at yet.
    var isUnread = false
    /// The schedule counts from here, so a time that was already dealt with does not come round again.
    var scheduledFrom: Date?
    /// Tells a failed run of a repeating task apart, which goes back to waiting either way.
    var lastRunFailed: Bool?

    /// A task sees its folder or the web, never both, so an injected web page cannot carry files away.
    /// A tool that decides for itself may have both.
    var usesWeb: Bool { folder == nil || provider.controlsPermissions }

    var repeats: Bool {
        switch schedule {
        case .now, .once: false
        case .daily, .weekdays, .weekly: true
        }
    }
}
