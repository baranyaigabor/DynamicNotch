import Foundation

/// Mutes every microphone at once until the call ends or the user unmutes.
///
/// The one thing that must not happen is a live microphone while the user believes they are
/// muted, so every doubt is settled towards staying muted:
/// - Virtual devices are left alone: muting them would cut shared computer sound. One that a
///   call records from may carry a voice from elsewhere (a phone as microphone), so it is
///   named as still heard unless it is known not to.
/// - Aggregate devices are not written to. Their members are microphones of their own and get
///   muted as such; an aggregate with an unmutable member counts as audible.
/// - A microphone counts as muted by its mute switch. Without one, only a volume of zero that
///   the driver declares as real silence counts.
/// - A microphone that something else unmutes is muted again, four times in half a minute at
///   most. Then it rests for half a minute, named by `audibleDevice`, and is tried again.
/// - An app that ends its call and records again within five minutes is muted again, unless the
///   user unmuted.
/// - The earlier state is saved before the first write. After a crash, `start()` restores it,
///   unless an app is still in the call or listening: then it stays muted, because a muted
///   microphone with an Unmute button beside it is the smaller harm.
@MainActor @Observable
final class MicMuteService {
    /// An app is using a microphone, or still holds the call it used one for.
    private(set) var isInCall = false
    private(set) var isMuted = false
    /// Name of a microphone that is not muted although it should be: the others may still hear the user.
    private(set) var audibleDevice: String?
    @ObservationIgnored var onChange: (() -> Void)?

    static let recordKey = "micMute.record"

    /// What has to survive a crash.
    private struct Record: Codable, Equatable {
        var muted = false
        var callers: Set<CallTracker.Caller> = []
        /// When the call was last looked at, so that one from days ago is not taken for this one.
        var seen: Date?
        /// Earlier value of every control that was taken over, by device UID.
        var devices: [String: [MicControl: Float]] = [:]
        /// The default input that was switched away from, and what took its place.
        var displaced: String?
        var replacement: String?
    }

    private static let attempts = 4
    private static let window: Duration = .seconds(30)
    private static let returnWindow: TimeInterval = 5 * 60
    /// How old a call left behind by a crash may be to still count as going on.
    private static let crashWindow: TimeInterval = 60 * 60
    private static let defaultInputKey = "default input"
    /// Below the noise floor of the 16 bit sound that calls carry.
    private static let silentDecibels: Float = -96
    /// Virtual inputs that add no voice of their own: the first two pass on computer sound,
    /// Krisp filters a real microphone, which is muted or named itself.
    private static let voiceless = ["microsoft teams audio", "zoomaudiodevice", "krisp"]

    @ObservationIgnored private let audio: MicAudioSystem
    @ObservationIgnored private let scheduler: MicScheduling
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let date: () -> Date
    @ObservationIgnored private var record = Record()
    @ObservationIgnored private var saved = Record()
    @ObservationIgnored private var calls = CallTracker()
    @ObservationIgnored private var processes: [MicProcess] = []
    @ObservationIgnored private var running = false
    @ObservationIgnored private var tries: [String: [Duration]] = [:]
    /// What another app kept unmuting, and when to try again.
    @ObservationIgnored private var surrendered: [String: Duration] = [:]
    /// The call that was unmuted automatically, in case it turns out to go on. Ends by the clock on
    /// the wall: a call in the morning is not the one from last night.
    @ObservationIgnored private var lapsed: (callers: Set<CallTracker.Caller>, until: Date)?
    @ObservationIgnored private var awaitsArrivals = false

    init(audio: MicAudioSystem, scheduler: MicScheduling, defaults: UserDefaults, date: @escaping () -> Date = { .now }) {
        self.date = date
        self.audio = audio
        self.scheduler = scheduler
        self.defaults = defaults
    }

    convenience init() { self.init(audio: CoreAudioMicSystem(), scheduler: MicScheduler(), defaults: .standard) }

    func start() {
        guard !running else { return }
        running = true
        awaitsArrivals = false
        load()
        audio.observe { [weak self] in self?.changed($0) }
        processes = audio.processes()
        if record.muted { calls.adopt(record.callers, among: processes) }
        updateCalls()
        if record.muted, !calls.isInCall {
            let isRecent = record.seen.map { date().timeIntervalSince($0) < Self.crashWindow } ?? false
            if record.callers.isEmpty || !isRecent { record.muted = false } else { lapse(record.callers) }
        }
        refresh()
    }

    /// Unmutes and restores every microphone.
    func stop() {
        if running {
            running = false
            audio.stopObserving()
            scheduler.cancel()
        } else {
            // Left over from a crash, with the feature turned off since. Once watched for, the
            // arrival of a device does the rest.
            guard !awaitsArrivals else { return }
            load()
            guard record != Record() else { return }
        }
        record.muted = false
        record.callers = []
        record.seen = nil
        calls = CallTracker()
        processes = []
        lapsed = nil
        forgetAttempts()
        restore()
        awaitLeftovers()
        publish(audible: nil)
    }

    /// A microphone that was away when the feature was turned off is restored when it returns.
    private func awaitLeftovers() {
        awaitsArrivals = record != Record()
        guard awaitsArrivals else { return audio.stopObserving() }
        audio.observeArrivals { [weak self] in
            guard let self, self.awaitsArrivals else { return }
            self.restore()
            if self.record == Record() { self.awaitLeftovers() }
        }
    }

    func toggle() {
        guard running else { return }
        record.muted.toggle()
        // What the user decides stands.
        lapsed = nil
        forgetAttempts()
        refresh()
    }

    #if DEBUG
    func loadPreview(inCall: Bool, muted: Bool, audibleDevice: String? = nil) { isInCall = inCall; isMuted = muted; self.audibleDevice = audibleDevice }
    #endif

    // MARK: Events

    private func changed(_ change: MicChange) {
        guard running else { return }
        switch change {
        case .processes:
            followCalls()
        case .devices:
            break
        case .suspend:
            calls.suspend()
        case .resume:
            calls.resume()
            followCalls()
        }
        refresh()
    }

    private func updateCalls() {
        processes = audio.processes()
        calls.update(processes, now: scheduler.now) { audio.isAlive($0) }
    }

    private func followCalls() {
        let wasInCall = calls.isInCall, callers = calls.callers
        updateCalls()
        if record.muted {
            if wasInCall, !calls.isInCall { lapse(callers) }
        } else {
            muteAgainIfBack()
        }
    }

    /// The call seems over: unmute, but remember who it was.
    private func lapse(_ callers: Set<CallTracker.Caller>) {
        record.muted = false
        lapsed = (callers, date().addingTimeInterval(Self.returnWindow))
        forgetAttempts()
    }

    private func muteAgainIfBack() {
        guard let lapsed else { return }
        let recording = processes.filter { $0.runsInput && CallTracker.counts($0) }
        guard !recording.isEmpty || date() >= lapsed.until else { return }
        self.lapsed = nil
        // Another app recording is a new conversation, in which the user may be talking already.
        record.muted = date() < lapsed.until && recording.allSatisfy { process in
            lapsed.callers.contains { CallTracker.isSameApp(process, as: $0) }
        }
    }

    private func refresh() {
        var audible: String?
        if record.muted {
            record.callers = calls.callers
            // To the minute is enough and saves writing on every change.
            if record.seen.map({ abs(date().timeIntervalSince($0)) >= 60 }) ?? true { record.seen = date() }
            save()
            audible = muteEverything()
        } else {
            record.callers = []
            record.seen = nil
            restore()
        }
        publish(audible: audible)
        scheduleNextLook()
    }

    /// One sleep until the next moment something changes by itself: a call ending, or a
    /// microphone that was given up being due again.
    private func scheduleNextLook() {
        let now = scheduler.now
        let retries = record.muted ? surrendered.values.filter { $0 > now } : []
        guard let next = ([calls.nextDeadline].compactMap { $0 } + retries).min() else { return scheduler.cancel() }
        scheduler.schedule(after: max(.zero, next - now)) { [weak self] in
            guard let self, self.running else { return }
            self.followCalls()
            self.refresh()
        }
    }

    private func publish(audible: String?) {
        let inCall = calls.isInCall, muted = record.muted
        guard inCall != isInCall || muted != isMuted || audible != audibleDevice else { return }
        if inCall != isInCall { isInCall = inCall }
        if muted != isMuted { isMuted = muted }
        if audible != audibleDevice { audibleDevice = audible }
        onChange?()
    }

    // MARK: Muting

    /// Returns the name of a microphone that can still be heard.
    private func muteEverything() -> String? {
        let found = audio.devices()
        // A reconnected microphone starts over.
        for key in Set(tries.keys) where key != Self.defaultInputKey && !found.contains(where: { $0.uid == key }) {
            tries[key] = nil
            surrendered[key] = nil
        }
        for device in found where Self.isMicrophone(device) { silence(device) }
        let devices = byUID(audio.devices())
        avoidLiveDefaultInput(devices)
        return microphoneStillHeard(devices)
    }

    private func silence(_ device: MicDevice) {
        let plans = Self.plans(device)
        let done = Self.silentPlan(of: device)
        // Nothing to write: muted before we came, or turned down as far as it goes.
        if done != nil || plans.allSatisfy({ Self.isSilent($0, on: device) }) {
            // Remember that, in case something changes it meanwhile.
            guard record.devices[device.uid] == nil else { return }
            for plan in done.map({ [$0] }) ?? plans { remember(plan, of: device) }
            return
        }
        guard allow(device.uid) else { return }
        for plan in plans {
            remember(plan, of: device)
            for control in plan { audio.write(control.silent, control, of: device.uid) }
            // Some drivers accept a write and ignore it.
            if audio.devices().first(where: { $0.uid == device.uid }).map(Self.isSilenced) == true { return }
        }
    }

    /// Saves the earlier values before anything is written. The first ones seen are the ones that count.
    private func remember(_ controls: [MicControl], of device: MicDevice) {
        for control in controls where record.devices[device.uid]?[control] == nil {
            record.devices[device.uid, default: [:]][control] = device.controls[control]
        }
        save()
    }

    /// An app that follows the default input must not end up on a microphone nobody can mute.
    private func avoidLiveDefaultInput(_ devices: [String: MicDevice]) {
        guard let current = audio.defaultInput(),
              parts(of: current, devices).contains(where: { Self.isMicrophone($0) && !Self.isSilenced($0) }) else { return }
        let muted = devices.values.filter { Self.isMicrophone($0) && Self.isSilenced($0) }
            .sorted { ($0.kind == .builtIn ? 0 : 1, $0.uid) < ($1.kind == .builtIn ? 0 : 1, $1.uid) }
        guard let other = muted.first, allow(Self.defaultInputKey) else { return }
        if current != record.replacement { record.displaced = current }
        record.replacement = other.uid
        save()
        audio.setDefaultInput(other.uid)
    }

    /// The most relevant microphone that can still be heard: one that an app in the call records
    /// from, then one that is open, then one that could be muted and is not.
    private func microphoneStillHeard(_ devices: [String: MicDevice]) -> String? {
        let preferred = audio.defaultInput()
        for app in processes where app.runsInput && CallTracker.counts(app) {
            var used = app.inputDevices.filter { devices[$0] != nil }
            // Private devices of an app cannot be looked into. They usually sit on the default
            // input, or on a virtual microphone that is open.
            if used.isEmpty {
                // One that all sound goes out through, such as an equalizer, is always open.
                let output = audio.defaultOutput()
                used = [preferred].compactMap { $0 }
                    + devices.values.filter { $0.kind == .virtual && $0.isRunning && $0.uid != output }.map(\.uid).sorted()
            }
            if let heard = used.flatMap({ parts(of: $0, devices) }).first(where: Self.isHeardWhenRecorded) { return heard.name }
        }
        // The app may have told nothing, or the default may have been moved away from under it.
        let live = devices.values.filter { Self.isMicrophone($0) && !Self.isSilenced($0) }
            .sorted { ($0.uid != preferred ? 1 : 0, $0.uid) < ($1.uid != preferred ? 1 : 0, $1.uid) }
        // A device turned down as far as it goes, which nobody uses, would warn for ever.
        return (live.first(where: \.isRunning) ?? live.first { device in
            !device.controls.isEmpty && (device.uid == preferred || !Self.plans(device).allSatisfy { Self.isSilent($0, on: device) })
        })?.name
    }

    private func parts(of uid: String, _ devices: [String: MicDevice]) -> [MicDevice] {
        guard let device = devices[uid] else { return [] }
        return device.kind == .aggregate ? device.members.compactMap { devices[$0] } : [device]
    }

    private static func isHeardWhenRecorded(_ device: MicDevice) -> Bool {
        if isMicrophone(device) { return !isSilenced(device) }
        let name = device.name.lowercased()
        return device.kind == .virtual && !voiceless.contains { name.contains($0) }
    }

    // MARK: Restoring

    /// Puts back what was saved. Devices that are away stay saved until they return.
    private func restore() {
        defer { save() }
        guard !record.devices.isEmpty || record.displaced != nil else { return }
        let devices = byUID(audio.devices())
        for (uid, earlier) in record.devices {
            guard let device = devices[uid] else { continue }
            // Volumes first, so that nothing is unmuted while still turned down.
            for (control, value) in earlier.sorted(by: { $0.key.kind == .volume && $1.key.kind != .volume }) {
                // Written even if it already reads so: a slow driver may still be applying our mute.
                // Each one is done by itself: a missing channel must not keep rewriting the others.
                if device.controls[control] != nil, audio.write(value, control, of: uid) { record.devices[uid]?[control] = nil }
            }
            if record.devices[uid]?.isEmpty == true { record.devices[uid] = nil }
        }
        restoreDefaultInput(devices)
    }

    private func restoreDefaultInput(_ devices: [String: MicDevice]) {
        guard let previous = record.displaced else { return }
        // A default the user has changed since is theirs to keep.
        if audio.defaultInput() == record.replacement {
            guard devices[previous] != nil, audio.setDefaultInput(previous) else { return }
        }
        record.displaced = nil
        record.replacement = nil
    }

    // MARK: Helpers

    private static func isMicrophone(_ device: MicDevice) -> Bool { device.kind == .builtIn || device.kind == .hardware }

    /// The ways to silence a device, best first: mute as a whole, mute per channel, then the volume.
    private static func plans(_ device: MicDevice) -> [[MicControl]] {
        [MicControl.Kind.mute, .volume].flatMap { kind in
            let whole = [MicControl(kind: kind, element: 0)]
            let channels = (1...max(device.channels, 1)).map { MicControl(kind: kind, element: UInt32($0)) }
            return [whole, channels].filter { $0.allSatisfy { device.controls[$0] != nil } }
        }
    }

    private static func isSilent(_ controls: [MicControl], on device: MicDevice) -> Bool {
        controls.allSatisfy { device.controls[$0] == $0.silent }
    }

    /// The plan by which a device is muted now. A mute switch is the only proof where there is
    /// one; a volume of zero proves something only if the driver says it is real silence.
    private static func silentPlan(of device: MicDevice) -> [MicControl]? {
        let all = plans(device)
        let switches = all.filter { $0[0].kind == .mute }
        let proof = switches.isEmpty
            ? all.filter { $0.allSatisfy { (device.decibelFloors[$0.element] ?? 0) <= silentDecibels } }
            : switches
        return proof.first { isSilent($0, on: device) }
    }

    private static func isSilenced(_ device: MicDevice) -> Bool { silentPlan(of: device) != nil }

    private func byUID(_ devices: [MicDevice]) -> [String: MicDevice] {
        Dictionary(devices.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// Keeps a tug-of-war with another app from going on for ever.
    private func allow(_ key: String) -> Bool {
        let now = scheduler.now
        if let retry = surrendered[key] {
            guard now >= retry else { return false }
            surrendered[key] = nil
        }
        let recent = tries[key, default: []].filter { now - $0 < Self.window } + [now]
        tries[key] = recent
        guard recent.count <= Self.attempts else { surrendered[key] = now + Self.window; return false }
        return true
    }

    private func forgetAttempts() {
        tries = [:]
        surrendered = [:]
    }

    private func load() {
        record = defaults.data(forKey: Self.recordKey).flatMap { try? JSONDecoder().decode(Record.self, from: $0) } ?? Record()
        saved = record
    }

    private func save() {
        guard record != saved else { return }
        saved = record
        if record == Record() {
            defaults.removeObject(forKey: Self.recordKey)
        } else if let data = try? JSONEncoder().encode(record) {
            defaults.set(data, forKey: Self.recordKey)
        }
    }
}
