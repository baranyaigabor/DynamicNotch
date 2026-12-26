import Foundation

/// Which apps are in a call. An app joins when it uses a microphone and stays while it records
/// or plays anything: apps often close the microphone when the user mutes inside them.
struct CallTracker {
    struct Caller: Codable, Hashable {
        var pid: pid_t
        var bundleID: String
    }

    /// How long a running app may be silent before its call counts as over. It may be
    /// reconnecting after a network drop, a wake or an audio server restart, which takes apps
    /// some seconds. Staying muted a little too long costs a click; going live too early
    /// cannot be taken back.
    static let grace: Duration = .seconds(30)
    /// An app that has quit is not coming back to this call.
    static let quitGrace: Duration = .seconds(5)

    private(set) var callers: Set<Caller> = []
    private var idle: [Caller: (since: Duration, grace: Duration)] = [:]
    private var isSuspended = false

    var isInCall: Bool { !callers.isEmpty }
    var nextDeadline: Duration? { idle.values.map { $0.since + $0.grace }.min() }

    /// Takes over the callers of an earlier run that are still around.
    mutating func adopt(_ earlier: Set<Caller>, among processes: [MicProcess]) {
        callers.formUnion(earlier.filter { caller in processes.contains { $0.pid == caller.pid && $0.bundleID == caller.bundleID } })
    }

    /// The Mac goes to sleep: nothing ends until it is back.
    mutating func suspend() {
        isSuspended = true
        idle = [:]
    }

    /// Every silent app gets its full grace again from the next look.
    mutating func resume() {
        isSuspended = false
        idle = [:]
    }

    mutating func update(_ processes: [MicProcess], now: Duration, isAlive: (pid_t) -> Bool) {
        let apps = processes.filter(Self.counts)
        for app in apps where app.runsInput { callers.insert(Caller(pid: app.pid, bundleID: app.bundleID)) }
        for caller in callers {
            if apps.contains(where: { ($0.runsInput || $0.runsOutput) && Self.belongs($0, to: caller) }) {
                idle[caller] = nil
            } else if !isSuspended {
                let since = idle[caller]?.since ?? now
                // Asked of the system, not of the process list: a restarted audio server lists nobody for a while.
                let grace = isAlive(caller.pid) ? Self.grace : Self.quitGrace
                if now - since >= grace {
                    callers.remove(caller)
                    idle[caller] = nil
                } else {
                    idle[caller] = (since, grace)
                }
            }
        }
    }

    /// Siri, dictation, sound recognition and audio drivers listen on their own, some of them
    /// all day. FaceTime and phone calls run in system processes too (avconferenced,
    /// TelephonyUtilities), so this cannot simply be "everything by Apple".
    private static let systemListeners = [
        "com.apple.corespeech", "com.apple.assistant", "com.apple.siri", "com.apple.speech", "com.apple.inputmethod.",
        "com.apple.accessibility.", "com.apple.universalaccess", "com.apple.audio.", "com.apple.audiomxd", "com.apple.coreaudiod",
        "com.apple.cmio.", "com.apple.controlcenter", "com.apple.powerchime", "com.apple.historicalaudiod", "historicalaudiod", "systemsoundserverd",
    ]

    static func counts(_ process: MicProcess) -> Bool {
        guard process.pid != getpid() else { return false }
        if process.bundleID.isEmpty { return !["/System/", "/usr/libexec/", "/usr/sbin/"].contains { process.path.hasPrefix($0) } }
        let id = process.bundleID.lowercased()
        return !systemListeners.contains { id.hasPrefix($0) }
    }

    /// Some apps record in one process and play in another, told apart by ".helper".
    private static func belongs(_ process: MicProcess, to caller: Caller) -> Bool {
        if process.pid == caller.pid { return true }
        let ours = app(caller.bundleID), theirs = app(process.bundleID)
        return ours.name == theirs.name && (ours.isHelper || theirs.isHelper)
    }

    /// The same app, also after a restart under a new process ID.
    static func isSameApp(_ process: MicProcess, as caller: Caller) -> Bool {
        // Every app with a web view shares these names, so only the very same process counts.
        caller.bundleID.isEmpty || caller.bundleID.lowercased().hasPrefix("com.apple.webkit.") ? process.pid == caller.pid : app(process.bundleID).name == app(caller.bundleID).name
    }

    private static func app(_ bundleID: String) -> (name: String, isHelper: Bool) {
        let id = bundleID.lowercased()
        guard let helper = id.range(of: ".helper") else { return (id, false) }
        return (String(id[..<helper.lowerBound]), true)
    }
}
