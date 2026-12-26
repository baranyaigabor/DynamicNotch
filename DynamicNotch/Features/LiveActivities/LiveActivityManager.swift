import Foundation

/// A single entry of the compact island. Views derive ticking text from the dates.
struct Activity: Identifiable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case recording, camera, meeting, timer, microphone, muted, agent, download, media, bridged

        /// Shown like on the iPhone: a colored dot instead of an entry of the island.
        var isPrivacyDot: Bool { self == .camera || self == .microphone }

        var priority: Int {
            switch self {
            // Being muted without noticing is worse than anything else here.
            case .muted: 100
            case .camera: 90
            case .meeting: 80
            case .timer: 70
            case .microphone: 60
            case .agent: 55
            case .download: 50
            case .media: 40
            // Some apps watch the screen all day. That must not push out what the user is doing.
            case .recording: 35
            case .bridged: 30
            }
        }
    }

    let kind: Kind
    var title = ""
    var startedAt: Date?
    var endsAt: Date?
    var progress: Double?
    var isPaused = false
    /// A finished timer. It needs an answer, so it goes before everything else.
    var isRinging = false
    var url: URL?

    var id: Kind { kind }
    var priority: Int { isRinging ? 200 : kind.priority }
}

/// Collects activities from every source. The state machines sort by priority.
@MainActor
final class LiveActivityManager {
    private var current: [Activity.Kind: Activity] = [:]
    var onChange: (([Activity]) -> Void)?

    /// Camera use nearly always implies the microphone, so the camera wins. So does the muted state.
    var activities: [Activity] {
        current.values.filter { !($0.kind == .microphone && (current[.camera] != nil || current[.muted] != nil)) }
    }

    func set(_ activity: Activity?, for kind: Activity.Kind) {
        guard current[kind] != activity else { return }
        current[kind] = activity
        onChange?(activities)
    }
}
