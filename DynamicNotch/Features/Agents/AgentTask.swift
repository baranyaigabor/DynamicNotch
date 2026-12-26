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

enum AgentAvailability: Equatable, Sendable {
    /// `missing`: neither the app nor the command line tool is there, so it is not offered at all.
    case checking, ready, missing, signedOut
    /// The app is installed, but not the command line tool that runs tasks.
    case needsCLI
    /// Something else sits where the tool should be.
    case unofficial
}

struct AgentTask: Identifiable, Codable, Equatable, Sendable {
    /// Hours and minutes are local wall clock time, so a daily task keeps its hour across time zones and DST.
    enum Schedule: Codable, Equatable, Sendable {
        case now
        case once(Date)
        case daily(hour: Int, minute: Int)
        /// On these days of the week. 1 is Sunday, as in `Calendar`.
        case days(Set<Int>, hour: Int, minute: Int)

        /// Also reads what earlier versions saved, which had one day or Monday to Friday.
        init(from decoder: Decoder) throws {
            enum Saved: Decodable {
                case now, once(Date), daily(hour: Int, minute: Int), days(Set<Int>, hour: Int, minute: Int)
                case weekdays(hour: Int, minute: Int), weekly(weekday: Int, hour: Int, minute: Int)
            }
            self = switch try Saved(from: decoder) {
            case .now: .now
            case .once(let date): .once(date)
            case .daily(let hour, let minute): .daily(hour: hour, minute: minute)
            case .days(let days, let hour, let minute): .days(days, hour: hour, minute: minute)
            case .weekdays(let hour, let minute): .days(Self.workweek, hour: hour, minute: minute)
            case .weekly(let weekday, let hour, let minute): .days([weekday], hour: hour, minute: minute)
            }
        }

        static let workweek: Set<Int> = [2, 3, 4, 5, 6]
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
    var usesWeb: Bool { folder == nil }

    var repeats: Bool {
        switch schedule {
        case .now, .once: false
        case .daily, .days: true
        }
    }
}
