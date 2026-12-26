import CoreAudio
import Foundation
import Testing
@testable import DynamicNotch

private let mainMute = MicControl(kind: .mute, element: 0)
private let mainVolume = MicControl(kind: .volume, element: 0)

private func mic(_ uid: String, _ kind: MicDevice.Kind = .hardware, muted: Float = 0) -> MicDevice {
    MicDevice(uid: uid, name: "\(uid) mic", kind: kind, controls: [mainMute: muted, mainVolume: 0.6])
}

/// Like the iPhone microphone: nothing about it can be written.
private func stubborn(_ uid: String = "phone") -> MicDevice { MicDevice(uid: uid, name: "\(uid) mic", kind: .hardware) }

private func app(_ pid: pid_t = 100, _ bundleID: String = "us.zoom.xos", input: Bool = true, output: Bool = true,
                 on devices: [String] = ["builtin"]) -> MicProcess {
    MicProcess(pid: pid, bundleID: bundleID, runsInput: input, runsOutput: output, inputDevices: input ? devices : [])
}

@MainActor
private final class FakeAudio: MicAudioSystem {
    var list = [mic("builtin", .builtIn)]
    var running: [MicProcess] = []
    var preferred: String? = "builtin"
    var output: String?
    var writes: [(uid: String, control: MicControl, value: Float)] = []
    /// Controls that accept a write and do not change.
    var deaf: Set<MicControl> = []
    var beforeWrite: (() -> Void)?
    /// Process IDs that no longer exist.
    var dead: Set<pid_t> = []
    private var handler: ((MicChange) -> Void)?
    private var arrivals: (() -> Void)?
    var observers: Int { (handler == nil ? 0 : 1) + (arrivals == nil ? 0 : 1) }
    var watchesEverything: Bool { handler != nil }

    func devices() -> [MicDevice] { list }
    func processes() -> [MicProcess] { running }
    func defaultInput() -> String? { preferred }
    func defaultOutput() -> String? { output }
    func setDefaultInput(_ uid: String) -> Bool { preferred = uid; return true }
    func write(_ value: Float, _ control: MicControl, of uid: String) -> Bool {
        beforeWrite?()
        guard let index = list.firstIndex(where: { $0.uid == uid }), list[index].controls[control] != nil else { return false }
        writes.append((uid, control, value))
        if !deaf.contains(control) { list[index].controls[control] = value }
        return true
    }
    func isAlive(_ pid: pid_t) -> Bool { !dead.contains(pid) }
    func observe(_ handler: @escaping @MainActor (MicChange) -> Void) { self.handler = handler; arrivals = nil }
    func observeArrivals(_ handler: @escaping @MainActor () -> Void) { arrivals = handler; self.handler = nil }
    func stopObserving() { handler = nil; arrivals = nil }

    func value(_ uid: String, _ control: MicControl = mainMute) -> Float? { list.first { $0.uid == uid }?.controls[control] }
    func run(_ processes: [MicProcess]) { running = processes; handler?(.processes) }
    func plug(_ device: MicDevice) { list.append(device); handler?(.devices); arrivals?() }
    func unplug(_ uid: String) { list.removeAll { $0.uid == uid }; handler?(.devices); arrivals?() }
    func quit(_ pid: pid_t) { dead.insert(pid); run(running.filter { $0.pid != pid }) }
    func send(_ change: MicChange) { handler?(change) }
    func setRunning(_ uid: String, _ isRunning: Bool) {
        guard let index = list.firstIndex(where: { $0.uid == uid }) else { return }
        list[index].isRunning = isRunning
        handler?(.devices)
    }
    func outside(_ uid: String, _ value: Float, _ control: MicControl = mainMute) {
        guard let index = list.firstIndex(where: { $0.uid == uid }) else { return }
        list[index].controls[control] = value
        handler?(.devices)
    }
    func choose(_ uid: String) { preferred = uid; handler?(.devices) }
}

@MainActor
private final class FakeScheduler: MicScheduling {
    var now: Duration = .zero
    private var pending: (at: Duration, action: () -> Void)?

    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) { pending = (now + delay, action) }
    func cancel() { pending = nil }
    func advance(_ seconds: Double) {
        // Whole milliseconds: fractions of a second do not add up exactly.
        let end = now + .milliseconds(Int((seconds * 1000).rounded()))
        while let next = pending, next.at <= end {
            pending = nil
            now = next.at
            next.action()
        }
        now = end
    }
}

@MainActor
private final class Rig {
    let audio = FakeAudio()
    let clock = FakeScheduler()
    let suite = "mic-tests-\(UUID().uuidString)"
    let defaults: UserDefaults
    var service: MicMuteService
    var changes = 0
    /// Time that passed on the wall only: asleep, or while the app was not running.
    var away: TimeInterval = 0
    private var date: () -> Date { { [unowned self] in Date(timeIntervalSinceReferenceDate: clock.now / .seconds(1) + away) } }

    init() {
        defaults = UserDefaults(suiteName: suite)!
        service = MicMuteService(audio: audio, scheduler: clock, defaults: defaults)
        service = MicMuteService(audio: audio, scheduler: clock, defaults: defaults, date: date)
        service.onChange = { [unowned self] in changes += 1 }
    }

    isolated deinit { defaults.removePersistentDomain(forName: suite) }

    /// A started service in a call, muted.
    func mutedCall() {
        audio.running = [app()]
        service.start()
        service.toggle()
    }

    /// What a force quit leaves behind: the same hardware and defaults, a new service.
    func crash() {
        audio.stopObserving()
        clock.cancel()
        service = MicMuteService(audio: audio, scheduler: clock, defaults: defaults, date: date)
    }
}

/// Real hardware, so only on request: `TEST_RUNNER_MIC_LIVE=1 xcodebuild test`. Does nothing
/// while any process uses a microphone.
@MainActor
struct MicMuteLiveTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIC_LIVE"] != nil))
    func mutesAndRestoresThisMac() async throws {
        let audio = CoreAudioMicSystem()
        let users = audio.processes().filter(\.runsInput)
        try #require(users.isEmpty, "Somebody is using a microphone: \(users.map(\.bundleID))")

        let before = audio.devices(), preferred = audio.defaultInput()
        let builtIn = try #require(before.first { $0.kind == .builtIn })
        let mute = MicControl(kind: .mute, element: 0)
        try #require(builtIn.controls[mute] == 0)
        print("MIC_LIVE before:", before.map { "\($0.name) \($0.kind) \($0.controls.map { "\($0.key.kind)\($0.key.element)=\($0.value)" }.sorted())" })
        func builtInMute() -> Float? { audio.devices().first { $0.uid == builtIn.uid }?.controls[mute] }

        let clock = ContinuousClock()
        print("MIC_LIVE read processes:", clock.measure { _ = audio.processes() }, "devices:", clock.measure { _ = audio.devices() })

        let suite = "mic-live-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let service = MicMuteService(audio: audio, scheduler: MicScheduler(), defaults: defaults)
        defer {
            service.stop()
            defaults.removePersistentDomain(forName: suite)
        }
        service.start()
        #expect(!service.isInCall)
        service.toggle()
        #expect(service.isMuted && builtInMute() == 1)
        // The mute switch did it: the volume was left alone.
        #expect(audio.devices().first { $0.uid == builtIn.uid }?.controls[MicControl(kind: .volume, element: 0)]
                == builtIn.controls[MicControl(kind: .volume, element: 0)])

        // Another app unmutes. Only the CoreAudio listener can tell the service.
        #expect(audio.write(0, mute, of: builtIn.uid))
        try await Task.sleep(for: .milliseconds(300))
        #expect(builtInMute() == 1)

        service.toggle()
        try await Task.sleep(for: .milliseconds(300))
        #expect(!service.isMuted && audio.devices() == before && audio.defaultInput() == preferred)
        #expect(defaults.data(forKey: MicMuteService.recordKey) == nil)

        // A microphone that was muted before stays muted through a whole round.
        #expect(audio.write(1, mute, of: builtIn.uid))
        defer { _ = audio.write(0, mute, of: builtIn.uid) }
        service.toggle()
        service.toggle()
        #expect(builtInMute() == 1)
        #expect(audio.write(0, mute, of: builtIn.uid))

        // A slider at zero is not silence on a microphone like this one: the switch must be set too.
        let volume = MicControl(kind: .volume, element: 0)
        let level = try #require(builtIn.controls[volume])
        #expect(audio.write(0, volume, of: builtIn.uid))
        defer { _ = audio.write(level, volume, of: builtIn.uid) }
        print("MIC_LIVE floor:", builtIn.decibelFloors)
        service.toggle()
        #expect(builtInMute() == 1 && service.audibleDevice == nil)
        service.toggle()
        #expect(builtInMute() == 0)
        #expect(audio.devices().first { $0.uid == builtIn.uid }?.controls[volume] == 0)
        print("MIC_LIVE done")
    }

    /// A sound played at volume 0 is enough to watch a process come and go. No microphone involved.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MIC_LIVE"] != nil))
    func hearsAboutAppsStartingAndStopping() async throws {
        let audio = CoreAudioMicSystem()
        var reports = 0
        audio.observe { if $0 == .processes { reports += 1 } }
        defer { audio.stopObserving() }

        let player = Process()
        player.executableURL = URL(filePath: "/usr/bin/afplay")
        player.arguments = ["-v", "0", "/System/Library/Sounds/Submarine.aiff"]
        try player.run()
        try await Task.sleep(for: .milliseconds(700))
        let playing = audio.processes().first { $0.pid == player.processIdentifier }
        #expect(playing?.runsOutput == true && playing?.runsInput == false)
        #expect(reports > 0)

        let before = reports
        player.waitUntilExit()
        try await Task.sleep(for: .milliseconds(700))
        #expect(reports > before)
        #expect(!audio.processes().contains { $0.pid == player.processIdentifier })
        let clock = ContinuousClock()
        print("MIC_LIVE process reports:", reports, "warm read:", clock.measure { _ = audio.processes() })
    }
}

@MainActor
struct MicSchedulerTests {
    @Test func runsOnlyWhatWasScheduledLast() async throws {
        let scheduler = MicScheduler()
        var ran: [Int] = []
        scheduler.schedule(after: .milliseconds(10)) { ran.append(1) }
        scheduler.schedule(after: .milliseconds(10)) { ran.append(2) }
        try await Task.sleep(for: .milliseconds(200))
        #expect(ran == [2])
        scheduler.schedule(after: .milliseconds(10)) { ran.append(3) }
        scheduler.cancel()
        try await Task.sleep(for: .milliseconds(200))
        #expect(ran == [2])
        #expect(scheduler.now >= .milliseconds(400))
    }
}

@MainActor
struct MicMuteRestoreTests {
    @Test func mutesEveryRealMicrophoneAndRestoresEachOne() {
        let rig = Rig()
        rig.audio.list = [mic("builtin", .builtIn), mic("usb", muted: 1), mic("teams", .virtual)]
        rig.mutedCall()
        #expect(rig.service.isMuted)
        #expect(rig.audio.value("builtin") == 1 && rig.audio.value("usb") == 1)
        #expect(rig.audio.value("teams") == 0)
        rig.service.toggle()
        #expect(!rig.service.isMuted)
        #expect(rig.audio.value("builtin") == 0)
        #expect(rig.audio.value("usb") == 1)
        #expect(!rig.audio.writes.contains { $0.uid == "teams" })
    }

    @Test func mutesChannelByChannelWhenThereIsNoMainMute() {
        let left = MicControl(kind: .mute, element: 1), right = MicControl(kind: .mute, element: 2)
        let rig = Rig()
        rig.audio.list = [MicDevice(uid: "usb", name: "usb", kind: .hardware, channels: 2, controls: [left: 0, right: 0])]
        rig.mutedCall()
        #expect(rig.audio.value("usb", left) == 1 && rig.audio.value("usb", right) == 1)
        rig.service.toggle()
        #expect(rig.audio.value("usb", left) == 0 && rig.audio.value("usb", right) == 0)
    }

    @Test func turnsTheVolumeDownWhenThereIsNoMute() {
        let rig = Rig()
        rig.audio.list = [MicDevice(uid: "usb", name: "usb", kind: .hardware, controls: [mainVolume: 0.7])]
        rig.mutedCall()
        #expect(rig.audio.value("usb", mainVolume) == 0)
        rig.service.toggle()
        #expect(rig.audio.value("usb", mainVolume) == 0.7)
    }

    @Test func fallsBackToTheVolumeWhenTheMuteSwitchDoesNothing() {
        let rig = Rig()
        rig.audio.deaf = [mainMute]
        rig.mutedCall()
        #expect(rig.audio.value("builtin", mainVolume) == 0)
        // There is a mute switch and it is off, so nothing proves silence.
        #expect(rig.service.audibleDevice == "builtin mic")
        rig.service.toggle()
        #expect(rig.audio.value("builtin", mainVolume) == 0.6)
    }

    @Test func warnsWhenNoControlWorks() {
        let rig = Rig()
        rig.audio.deaf = [mainMute, mainVolume]
        rig.mutedCall()
        #expect(rig.service.audibleDevice == "builtin mic")
    }

    @Test func savesTheEarlierStateBeforeTouchingTheHardware() {
        let rig = Rig()
        var savedAtFirstWrite: Bool?
        rig.audio.beforeWrite = { [unowned rig] in
            guard savedAtFirstWrite == nil else { return }
            let saved = rig.defaults.data(forKey: MicMuteService.recordKey).map { String(decoding: $0, as: UTF8.self) }
            savedAtFirstWrite = saved?.contains("builtin") ?? false
        }
        rig.mutedCall()
        #expect(savedAtFirstWrite == true)
    }

    @Test func leavesNothingBehindAfterUnmuting() {
        let rig = Rig()
        rig.mutedCall()
        rig.service.toggle()
        #expect(rig.defaults.data(forKey: MicMuteService.recordKey) == nil)
    }
}

@MainActor
struct MicMuteHotPlugTests {
    @Test func mutesAMicrophoneThatArrivesWhileMuted() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.plug(mic("usb"))
        #expect(rig.audio.value("usb") == 1)
        rig.service.toggle()
        #expect(rig.audio.value("usb") == 0)
    }

    @Test func restoresAMicrophoneThatComesBackLater() {
        let rig = Rig()
        rig.audio.list.append(mic("usb"))
        rig.mutedCall()
        let muted = rig.audio.list[1]
        rig.audio.unplug("usb")
        rig.service.toggle()
        rig.audio.plug(muted)
        #expect(rig.audio.value("usb") == 0)
        #expect(rig.defaults.data(forKey: MicMuteService.recordKey) == nil)
    }

    @Test func keepsTheFirstStateAcrossAReconnectWhileMuted() {
        let rig = Rig()
        rig.audio.list.append(mic("usb"))
        rig.mutedCall()
        let muted = rig.audio.list[1]
        rig.audio.unplug("usb")
        rig.audio.plug(muted)
        rig.service.toggle()
        #expect(rig.audio.value("usb") == 0)
    }
}

@MainActor
struct MicMuteRecoveryTests {
    @Test func restoresAfterACrashWhenTheCallIsOver() {
        let rig = Rig()
        rig.audio.list.append(mic("usb", muted: 1))
        rig.mutedCall()
        rig.crash()
        rig.audio.running = []
        rig.service.start()
        #expect(!rig.service.isMuted)
        #expect(rig.audio.value("builtin") == 0 && rig.audio.value("usb") == 1)
    }

    @Test func staysMutedAfterACrashWhileTheCallGoesOn() {
        let rig = Rig()
        rig.mutedCall()
        rig.crash()
        rig.audio.running = [app(input: false)]
        rig.service.start()
        #expect(rig.service.isMuted && rig.service.isInCall)
        #expect(rig.audio.value("builtin") == 1)
        rig.audio.quit(100)
        rig.clock.advance(5)
        #expect(!rig.service.isMuted)
        #expect(rig.audio.value("builtin") == 0)
    }

    @Test func staysMutedAfterACrashWhenAnotherAppIsListening() {
        let rig = Rig()
        rig.mutedCall()
        rig.crash()
        rig.audio.running = [app(200, "com.google.Chrome")]
        rig.service.start()
        #expect(rig.service.isMuted)
    }

    @Test func stopRestoresLeftoversEvenIfNeverStarted() {
        let rig = Rig()
        rig.mutedCall()
        rig.crash()
        rig.service.stop()
        #expect(rig.audio.value("builtin") == 0)
    }

    @Test func startAndStopCanBeRepeated() {
        let rig = Rig()
        rig.service.start()
        rig.service.start()
        #expect(rig.audio.observers == 1)
        rig.service.toggle()
        rig.service.stop()
        rig.service.stop()
        #expect(rig.audio.observers == 0)
        #expect(!rig.service.isMuted && !rig.service.isInCall)
        #expect(rig.audio.value("builtin") == 0)
    }

    @Test func doesNothingWhileStopped() {
        let rig = Rig()
        rig.service.toggle()
        #expect(!rig.service.isMuted && rig.audio.writes.isEmpty)
    }
}

@MainActor
struct MicMuteCallTests {
    @Test func showsTheCallWithoutMutingAnything() {
        let rig = Rig()
        rig.service.start()
        #expect(!rig.service.isInCall)
        rig.audio.run([app()])
        #expect(rig.service.isInCall && !rig.service.isMuted)
        #expect(rig.audio.writes.isEmpty)
    }

    @Test func staysMutedWhenTheAppClosesTheMicrophone() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(input: false)])
        rig.clock.advance(600)
        #expect(rig.service.isMuted && rig.service.isInCall)
        #expect(rig.audio.value("builtin") == 1)
    }

    @Test func unmutesHalfAMinuteAfterTheAppStopsUsingSound() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(input: false, output: false)])
        rig.clock.advance(29.9)
        #expect(rig.service.isMuted && rig.service.isInCall)
        rig.clock.advance(0.1)
        #expect(!rig.service.isMuted && !rig.service.isInCall)
        #expect(rig.audio.value("builtin") == 0)
    }

    @Test func unmutesFiveSecondsAfterTheAppQuits() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.quit(100)
        rig.clock.advance(4.9)
        #expect(rig.service.isMuted)
        rig.clock.advance(0.1)
        #expect(!rig.service.isMuted)
    }

    @Test func survivesAShortGap() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([])
        rig.clock.advance(4)
        rig.audio.run([app()])
        rig.clock.advance(60)
        #expect(rig.service.isMuted)
    }

    @Test func looksAgainBeforeEndingACall() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(input: false, output: false)])
        rig.audio.running = [app(input: false)]
        rig.clock.advance(60)
        #expect(rig.service.isMuted)
    }

    @Test func aBrowserThatKeepsPlayingKeepsTheMute() {
        let rig = Rig()
        rig.audio.running = [app(300, "com.apple.WebKit.GPU")]
        rig.service.start()
        rig.service.toggle()
        rig.audio.run([app(300, "com.apple.WebKit.GPU", input: false)])
        rig.clock.advance(3600)
        #expect(rig.service.isMuted)
    }

    @Test func soundFromAHelperOfTheSameAppKeepsTheCall() {
        let rig = Rig()
        rig.audio.running = [app(100, "com.microsoft.teams2.helper", output: false)]
        rig.service.start()
        rig.service.toggle()
        rig.audio.run([app(101, "com.microsoft.teams2", input: false)])
        rig.clock.advance(60)
        #expect(rig.service.isMuted)
    }

    @Test func soundFromAnUnrelatedAppDoesNotKeepTheCall() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(500, "com.apple.Music", input: false)])
        rig.clock.advance(30)
        #expect(!rig.service.isMuted)
    }

    @Test(arguments: ["com.apple.historicalaudiod", "com.apple.CoreSpeech", "com.apple.corespeechd_system", "com.apple.assistantd", "com.apple.Siri",
                      "com.apple.accessibility.heard", "com.apple.universalaccessd", "com.apple.SpeechRecognitionCore.speechrecognitiond",
                      "com.apple.audio.Core-Audio-Driver-Service.helper", "com.apple.cmio.ContinuityCaptureAgent"])
    func systemListenersAreNotACall(bundleID: String) {
        let rig = Rig()
        rig.audio.running = [app(100, bundleID)]
        rig.service.start()
        #expect(!rig.service.isInCall)
    }

    @Test func systemDaemonsWithoutABundleAreNotACall() {
        let rig = Rig()
        rig.audio.running = [MicProcess(pid: 9, bundleID: "", path: "/usr/libexec/historicalaudiod", runsInput: true)]
        rig.service.start()
        #expect(!rig.service.isInCall)
        rig.audio.run([MicProcess(pid: 10, bundleID: "", path: "/opt/homebrew/bin/ffmpeg", runsInput: true)])
        #expect(rig.service.isInCall)
    }

    @Test(arguments: ["com.apple.avconferenced", "com.apple.TelephonyUtilities", "com.apple.WebKit.GPU"])
    func systemProcessesThatCarryCallsCount(bundleID: String) {
        let rig = Rig()
        rig.audio.running = [app(100, bundleID)]
        rig.service.start()
        #expect(rig.service.isInCall)
    }

    @Test func ourOwnProcessIsNotACall() {
        let rig = Rig()
        rig.audio.running = [app(ProcessInfo.processInfo.processIdentifier, "com.dynamicnotch.app")]
        rig.service.start()
        #expect(!rig.service.isInCall)
    }

    @Test func unmutingWorksWithoutACall() {
        let rig = Rig()
        rig.service.start()
        rig.service.toggle()
        #expect(rig.service.isMuted)
        rig.clock.advance(60)
        #expect(rig.service.isMuted)
        rig.service.toggle()
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
    }

    @Test func reportsOnlyVisibleChanges() {
        let rig = Rig()
        rig.service.start()
        #expect(rig.changes == 0)
        rig.audio.run([app()])
        #expect(rig.changes == 1)
        rig.audio.run([app(), app(500, "com.apple.Music", input: false)])
        #expect(rig.changes == 1)
        rig.service.toggle()
        #expect(rig.changes == 2)
    }
}

@MainActor
struct MicMuteUnmutableTests {
    private func phoneCall(on device: String) -> Rig {
        let rig = Rig()
        rig.audio.list = [stubborn(), mic("builtin", .builtIn)]
        rig.audio.preferred = "phone"
        rig.audio.running = [app(on: [device])]
        rig.service.start()
        rig.service.toggle()
        return rig
    }

    @Test func movesTheDefaultInputToAMutedMicrophoneAndBack() {
        let rig = phoneCall(on: "builtin")
        #expect(rig.audio.preferred == "builtin")
        rig.service.toggle()
        #expect(rig.audio.preferred == "phone")
    }

    @Test func keepsADefaultTheUserChoseInTheMeantime() {
        let rig = phoneCall(on: "builtin")
        rig.audio.list.append(mic("usb"))
        rig.audio.choose("usb")
        rig.service.toggle()
        #expect(rig.audio.preferred == "usb")
    }

    @Test func movesTheDefaultBackAfterACrash() {
        let rig = phoneCall(on: "builtin")
        rig.crash()
        rig.audio.running = []
        rig.service.start()
        #expect(rig.audio.preferred == "phone")
    }

    @Test func warnsWhileAnAppStillUsesTheUnmutableMicrophone() {
        let rig = phoneCall(on: "phone")
        #expect(rig.service.audibleDevice == "phone mic")
        rig.audio.run([app(on: ["builtin"])])
        #expect(rig.service.audibleDevice == nil)
        rig.audio.run([app(on: ["phone"])])
        #expect(rig.service.audibleDevice == "phone mic")
        rig.service.toggle()
        #expect(rig.service.audibleDevice == nil)
    }

    @Test func warnsAboutAnUnmutableMicrophoneInsideAnAggregate() {
        let rig = phoneCall(on: "builtin")
        rig.audio.plug(MicDevice(uid: "both", name: "Aggregate", kind: .aggregate, members: ["builtin", "phone"]))
        rig.audio.run([app(on: ["both"])])
        #expect(rig.service.audibleDevice == "phone mic")
    }

    @Test func assumesTheDefaultWhenTheDeviceOfAnAppIsUnknown() {
        let rig = Rig()
        rig.audio.list = [stubborn()]
        rig.audio.preferred = "phone"
        rig.audio.running = [app(on: [])]
        rig.service.start()
        rig.service.toggle()
        #expect(rig.service.isMuted && rig.service.audibleDevice == "phone mic")
    }

    @Test func doesNotWarnWhenNotMuted() {
        let rig = Rig()
        rig.audio.list = [stubborn()]
        rig.audio.preferred = "phone"
        rig.audio.running = [app(on: ["phone"])]
        rig.service.start()
        #expect(rig.service.audibleDevice == nil)
    }
}

@MainActor
struct MicMuteOutsideChangeTests {
    @Test func mutesAgainWhenSomethingElseUnmutes() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.outside("builtin", 0)
        #expect(rig.audio.value("builtin") == 1 && rig.service.isMuted)
    }

    @Test func aMicrophoneMutedBeforeStaysMutedEvenIfUnmutedInBetween() {
        let rig = Rig()
        rig.audio.list = [mic("builtin", .builtIn, muted: 1)]
        rig.mutedCall()
        rig.audio.outside("builtin", 0)
        rig.service.toggle()
        #expect(rig.audio.value("builtin") == 1)
    }

    @Test func givesUpAndWarnsInsteadOfFightingForEver() {
        let rig = Rig()
        rig.mutedCall()
        for _ in 0..<50 { rig.audio.outside("builtin", 0) }
        #expect(rig.audio.writes.count <= 8)
        #expect(rig.service.isMuted && rig.service.audibleDevice == "builtin mic")
        rig.service.toggle()
        rig.service.toggle()
        #expect(rig.audio.value("builtin") == 1 && rig.service.audibleDevice == nil)
    }

    @Test func rareOutsideChangesAreAlwaysUndone() {
        let rig = Rig()
        rig.mutedCall()
        for _ in 0..<10 {
            rig.clock.advance(60)
            rig.audio.outside("builtin", 0)
            #expect(rig.audio.value("builtin") == 1)
        }
    }

    @Test func doesNotFightOverTheDefaultInputForEver() {
        let rig = Rig()
        rig.audio.list = [stubborn(), mic("builtin", .builtIn)]
        rig.audio.running = [app(on: ["phone"])]
        rig.service.start()
        rig.service.toggle()
        for _ in 0..<50 { rig.audio.choose("phone") }
        #expect(rig.audio.preferred == "phone")
        #expect(rig.service.audibleDevice == "phone mic")
    }
}

/// A muted call of Zoom whose sound has stopped for long enough to end it.
@MainActor
private func lapsedCall() -> Rig {
    let rig = Rig()
    rig.mutedCall()
    rig.audio.run([app(input: false, output: false)])
    rig.clock.advance(30)
    return rig
}

@MainActor
struct MicMuteSilenceTests {
    private func builtIn(volume: Float, floor: Float) -> MicDevice {
        var device = mic("builtin", .builtIn)
        device.controls[mainVolume] = volume
        device.decibelFloors = [0: floor]
        return device
    }

    private func volumeOnly(_ volume: Float, floor: Float?) -> MicDevice {
        var device = MicDevice(uid: "usb", name: "usb mic", kind: .hardware, controls: [mainVolume: volume])
        if let floor { device.decibelFloors = [0: floor] }
        return device
    }

    @Test(arguments: [Float(-12), -96])
    func aSliderAtZeroDoesNotReplaceTheMuteSwitch(floor: Float) {
        let rig = Rig()
        rig.audio.list = [builtIn(volume: 0, floor: floor)]
        rig.mutedCall()
        #expect(rig.audio.value("builtin") == 1 && rig.service.audibleDevice == nil)
        rig.service.toggle()
        #expect(rig.audio.value("builtin") == 0 && rig.audio.value("builtin", mainVolume) == 0)
        #expect(rig.defaults.data(forKey: MicMuteService.recordKey) == nil)
    }

    @Test func aDeadMuteSwitchIsStillHeardEvenWithASilentVolume() {
        let rig = Rig()
        rig.audio.list = [builtIn(volume: 0.6, floor: -96)]
        rig.audio.deaf = [mainMute]
        rig.mutedCall()
        #expect(rig.audio.value("builtin", mainVolume) == 0)
        #expect(rig.service.audibleDevice == "builtin mic")
    }

    @Test(arguments: [(Float(-96), false), (-127.5, false), (-12, true), (-60, true)])
    func aVolumeCountsOnlyWhereItReachesSilence(floor: Float, heard: Bool) {
        let rig = Rig()
        rig.audio.list = [volumeOnly(0.7, floor: floor)]
        rig.audio.preferred = "usb"
        rig.mutedCall()
        #expect(rig.audio.value("usb", mainVolume) == 0)
        #expect(rig.service.audibleDevice == (heard ? "usb mic" : nil))
        rig.service.toggle()
        #expect(rig.audio.value("usb", mainVolume) == 0.7)
    }

    @Test func aVolumeOfUnknownRangeIsNotTrusted() {
        let rig = Rig()
        rig.audio.list = [volumeOnly(0.7, floor: nil)]
        rig.audio.preferred = "usb"
        rig.mutedCall()
        #expect(rig.audio.value("usb", mainVolume) == 0 && rig.service.audibleDevice == "usb mic")
    }

    @Test func remembersAVolumeThatWasAlreadyDown() {
        let rig = Rig()
        rig.audio.list = [volumeOnly(0, floor: -12)]
        rig.audio.preferred = "usb"
        rig.mutedCall()
        #expect(rig.audio.writes.isEmpty && rig.service.audibleDevice == "usb mic")
        rig.audio.outside("usb", 0.5, mainVolume)
        #expect(rig.audio.value("usb", mainVolume) == 0)
        rig.service.toggle()
        #expect(rig.audio.value("usb", mainVolume) == 0)
    }
}

@MainActor
struct MicMuteGraceTests {
    @Test func survivesAReconnectAndAServerRestart() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(input: false, output: false)])
        rig.clock.advance(6)
        rig.audio.run([app()])
        #expect(rig.service.isMuted && rig.audio.value("builtin") == 1)
        // A restarted audio server lists nobody for a while, although the app is running.
        rig.audio.run([])
        rig.clock.advance(20)
        #expect(rig.service.isMuted && rig.audio.value("builtin") == 1)
    }

    @Test(arguments: [app(), app(101), app(102, "us.zoom.xos.helper")])
    func mutesAgainWhenTheSameAppRecordsSoonAfter(back: MicProcess) {
        let rig = lapsedCall()
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
        rig.clock.advance(120)
        rig.audio.run([back])
        #expect(rig.service.isMuted && rig.service.isInCall)
        #expect(rig.audio.value("builtin") == 1)
        rig.service.toggle()
        #expect(rig.audio.value("builtin") == 0)
    }

    @Test func mutesAgainAfterTheAppQuitAndCameBack() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.quit(100)
        rig.clock.advance(5)
        #expect(!rig.service.isMuted)
        rig.audio.run([app(101)])
        #expect(rig.service.isMuted && rig.audio.value("builtin") == 1)
    }

    @Test func leavesTheAppAloneWhenItOnlyPlays() {
        let rig = lapsedCall()
        rig.audio.run([app(input: false)])
        #expect(!rig.service.isMuted)
    }

    @Test func forgetsTheCallAfterFiveMinutes() {
        let rig = lapsedCall()
        rig.clock.advance(301)
        rig.audio.run([app()])
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
    }

    @Test func doesNotMuteAnotherApp() {
        let rig = lapsedCall()
        rig.audio.run([app(200, "com.google.Chrome")])
        #expect(rig.service.isInCall && !rig.service.isMuted)
    }

    @Test func anotherConversationEndsTheOldOne() {
        let rig = lapsedCall()
        let teams = app(200, "com.microsoft.teams2")
        rig.audio.run([teams])
        rig.audio.run([teams, app()])
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
    }

    @Test func theCallFromLastNightIsOver() {
        let rig = lapsedCall()
        rig.away = 10 * 3600
        rig.audio.run([app()])
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
    }

    @Test func aCrashFromDaysAgoOnlyRestores() {
        let rig = Rig()
        rig.mutedCall()
        rig.crash()
        rig.audio.running = []
        rig.away = 3 * 24 * 3600
        rig.service.start()
        rig.audio.run([app(101)])
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
    }

    @Test func aSharedWebProcessNameIsNotTheSameApp() {
        let caller = CallTracker.Caller(pid: 100, bundleID: "com.apple.WebKit.GPU")
        #expect(CallTracker.isSameApp(app(100, "com.apple.WebKit.GPU"), as: caller))
        #expect(!CallTracker.isSameApp(app(101, "com.apple.WebKit.GPU"), as: caller))
    }

    @Test func anUnmuteByTheUserIsNeverUndone() {
        let rig = Rig()
        rig.mutedCall()
        rig.service.toggle()
        rig.audio.run([app(input: false, output: false)])
        rig.clock.advance(30)
        rig.audio.run([app()])
        #expect(!rig.service.isMuted && rig.audio.value("builtin") == 0)
    }

    @Test func anUnmuteAfterTheAutomaticRemuteStays() {
        let rig = lapsedCall()
        rig.audio.run([app()])
        rig.service.toggle()
        rig.audio.run([app(input: false)])
        rig.audio.run([app()])
        #expect(!rig.service.isMuted)
    }

    @Test func turningTheFeatureOffForgetsTheCall() {
        let rig = lapsedCall()
        rig.service.stop()
        rig.service.start()
        rig.audio.run([app()])
        #expect(!rig.service.isMuted)
    }

    @Test func mutesAgainWhenTheAppReturnsAfterACrashOfOurs() {
        let rig = Rig()
        rig.mutedCall()
        rig.crash()
        rig.audio.running = []
        rig.audio.dead = [100]
        rig.service.start()
        #expect(!rig.service.isMuted)
        rig.audio.run([app(101)])
        #expect(rig.service.isMuted)
    }

    @Test func timeAsleepDoesNotEndTheCall() {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(input: false, output: false)])
        rig.clock.advance(25)
        rig.audio.send(.suspend)
        rig.clock.advance(3600)
        #expect(rig.service.isMuted)
        rig.audio.send(.resume)
        rig.clock.advance(29)
        #expect(rig.service.isMuted && rig.audio.value("builtin") == 1)
        rig.clock.advance(1)
        #expect(!rig.service.isMuted)
    }
}

@MainActor
struct MicMuteStillHeardTests {
    /// The iPhone microphone is the default and in use. The app tells nothing useful about its device.
    @Test(arguments: [["VPAUAggregate-private"], []])
    func namesARunningMicrophoneAfterMovingTheDefaultAway(devices: [String]) {
        let rig = Rig()
        var phone = stubborn()
        phone.isRunning = true
        rig.audio.list = [phone, mic("builtin", .builtIn)]
        rig.audio.preferred = "phone"
        rig.audio.running = [app(on: devices)]
        rig.service.start()
        rig.service.toggle()
        #expect(rig.audio.preferred == "builtin")
        #expect(rig.service.audibleDevice == "phone mic")
    }

    @Test func followsTheMicrophoneStartingAndStopping() {
        let rig = Rig()
        rig.audio.list = [mic("builtin", .builtIn), stubborn()]
        rig.mutedCall()
        // Merely being there is not worth a warning.
        #expect(rig.service.audibleDevice == nil)
        rig.audio.setRunning("phone", true)
        #expect(rig.service.audibleDevice == "phone mic")
        rig.audio.setRunning("phone", false)
        #expect(rig.service.audibleDevice == nil)
    }

    private func virtual(_ name: String, running: Bool = true) -> MicDevice {
        var device = MicDevice(uid: "virtual", name: name, kind: .virtual)
        device.isRunning = running
        return device
    }

    private func call(on devices: [String], with device: MicDevice, preferred: String = "builtin") -> Rig {
        let rig = Rig()
        rig.audio.list = [mic("builtin", .builtIn), device]
        rig.audio.preferred = preferred
        rig.audio.running = [app(on: devices)]
        rig.service.start()
        rig.service.toggle()
        return rig
    }

    @Test func namesAVirtualMicrophoneTheCallRecordsFrom() {
        let rig = call(on: ["virtual"], with: virtual("Camo"))
        #expect(rig.service.audibleDevice == "Camo")
        #expect(!rig.audio.writes.contains { $0.uid == "virtual" })
    }

    @Test(arguments: ["Microsoft Teams Audio", "ZoomAudioDevice", "krisp microphone"])
    func virtualDevicesThatCarryNoVoiceOfTheirOwnAreNotNamed(name: String) {
        #expect(call(on: ["virtual", "builtin"], with: virtual(name)).service.audibleDevice == nil)
    }

    @Test func aVirtualMicrophoneNobodyRecordsFromIsNotNamed() {
        #expect(call(on: ["builtin"], with: virtual("Camo")).service.audibleDevice == nil)
    }

    @Test func assumesAVirtualDefaultOrARunningVirtualWhenTheDeviceOfAnAppIsUnknown() {
        #expect(call(on: [], with: virtual("Camo", running: false), preferred: "virtual").service.audibleDevice == "Camo")
        #expect(call(on: ["private"], with: virtual("Camo")).service.audibleDevice == "Camo")
        #expect(call(on: ["private"], with: virtual("Camo", running: false)).service.audibleDevice == nil)
    }

    @Test func anEqualizerThatPlaysAllSoundIsNoMicrophone() {
        let rig = call(on: ["private"], with: virtual("eqMac"))
        #expect(rig.service.audibleDevice == "eqMac")
        rig.audio.output = "virtual"
        rig.audio.run([app(on: ["private"])])
        #expect(rig.service.audibleDevice == nil)
    }

    @Test func anUnusedWebcamTurnedDownDoesNotWarnForEver() {
        let rig = Rig()
        rig.audio.list.append(MicDevice(uid: "webcam", name: "Webcam", kind: .hardware, controls: [mainVolume: 0.5]))
        rig.mutedCall()
        #expect(rig.audio.value("webcam", mainVolume) == 0 && rig.service.audibleDevice == nil)
        rig.audio.setRunning("webcam", true)
        #expect(rig.service.audibleDevice == "Webcam")
    }

    @Test func aMissingChannelDoesNotUndoTheUsersOwnMute() {
        let rig = Rig(), left = MicControl(kind: .mute, element: 1), right = MicControl(kind: .mute, element: 2)
        rig.audio.list = [MicDevice(uid: "stereo", name: "Stereo", kind: .hardware, channels: 2, controls: [left: 0, right: 0])]
        rig.mutedCall()
        rig.audio.unplug("stereo")
        rig.service.toggle()
        rig.audio.plug(MicDevice(uid: "stereo", name: "Stereo", kind: .hardware, channels: 2, controls: [left: 1]))
        #expect(rig.audio.value("stereo", left) == 0)
        rig.audio.outside("stereo", 1, left)
        #expect(rig.audio.value("stereo", left) == 1)
    }

    @Test func namesAVirtualMicrophoneInsideAnAggregate() {
        let rig = call(on: ["builtin"], with: virtual("Camo"))
        rig.audio.plug(MicDevice(uid: "both", name: "Aggregate", kind: .aggregate, members: ["builtin", "virtual"]))
        rig.audio.run([app(on: ["both"])])
        #expect(rig.service.audibleDevice == "Camo")
    }

    @Test func namesWhatTheCallRecordsFromBeforeAnythingElse() {
        let rig = Rig()
        var other = stubborn("other")
        other.isRunning = true
        rig.audio.list = [mic("builtin", .builtIn), other, stubborn()]
        rig.audio.running = [app(on: ["phone"])]
        rig.audio.preferred = "other"
        rig.service.start()
        rig.service.toggle()
        #expect(rig.service.audibleDevice == "phone mic")
    }
}

@MainActor
struct MicMuteGivingUpTests {
    /// Muted inside the app, so nobody records, and something else keeps unmuting the hardware.
    private func givenUp() -> Rig {
        let rig = Rig()
        rig.mutedCall()
        rig.audio.run([app(input: false)])
        for _ in 0..<5 { rig.audio.outside("builtin", 0) }
        return rig
    }

    @Test func warnsAlthoughNobodyRecords() {
        let rig = givenUp()
        #expect(rig.audio.value("builtin") == 0)
        #expect(rig.service.isMuted && rig.service.audibleDevice == "builtin mic")
    }

    @Test func triesAgainHalfAMinuteLater() {
        let rig = givenUp()
        rig.clock.advance(29)
        #expect(rig.audio.value("builtin") == 0)
        rig.clock.advance(1)
        #expect(rig.audio.value("builtin") == 1 && rig.service.audibleDevice == nil)
    }

    @Test func givesUpAgainAndAgainWithoutSpinning() {
        let rig = givenUp()
        for _ in 0..<3 {
            rig.clock.advance(30)
            for _ in 0..<50 { rig.audio.outside("builtin", 0) }
            #expect(rig.service.audibleDevice == "builtin mic")
        }
        #expect(rig.audio.writes.count <= 20)
        rig.clock.advance(3600)
        #expect(rig.audio.value("builtin") == 1)
    }

    @Test func nothingIsScheduledForAGivenUpMicrophoneAfterUnmuting() {
        let rig = givenUp()
        rig.service.toggle()
        let writes = rig.audio.writes.count
        rig.clock.advance(3600)
        #expect(rig.audio.writes.count == writes && rig.audio.value("builtin") == 0)
    }
}

@MainActor
struct MicMuteLeftoverTests {
    /// Muted a USB microphone, lost it, then the feature was turned off.
    private func turnedOffWithoutUSB() -> (Rig, MicDevice) {
        let rig = Rig()
        rig.audio.list.append(mic("usb"))
        rig.mutedCall()
        let muted = rig.audio.list[1]
        rig.audio.unplug("usb")
        rig.service.stop()
        return (rig, muted)
    }

    @Test func restoresAMicrophonePluggedInWhileTurnedOff() {
        let (rig, usb) = turnedOffWithoutUSB()
        #expect(rig.audio.observers == 1 && !rig.audio.watchesEverything)
        rig.service.stop()
        rig.audio.plug(usb)
        #expect(rig.audio.value("usb") == 0)
        #expect(rig.defaults.data(forKey: MicMuteService.recordKey) == nil)
        #expect(rig.audio.observers == 0)
    }

    @Test func alsoWatchesForItAfterARestartWithTheFeatureOff() {
        let (rig, usb) = turnedOffWithoutUSB()
        rig.crash()
        rig.service.stop()
        rig.audio.plug(usb)
        #expect(rig.audio.value("usb") == 0 && rig.audio.observers == 0)
    }

    @Test func turningTheFeatureOnAgainWatchesEverything() {
        let (rig, usb) = turnedOffWithoutUSB()
        rig.service.start()
        #expect(rig.audio.watchesEverything && rig.audio.observers == 1)
        rig.audio.plug(usb)
        #expect(rig.audio.value("usb") == 0)
    }

    @Test func watchesNothingWhenThereIsNothingToRestore() {
        let rig = Rig()
        rig.service.stop()
        rig.mutedCall()
        rig.service.stop()
        #expect(rig.audio.observers == 0)
    }
}

/// Uses a private aggregate device, which no other app can see and which has no streams: the one
/// way to make CoreAudio report a change without touching the user's hardware.
@MainActor
struct AudioListenerTests {
    private func changeDeviceList() async throws {
        let description: [String: Any] = [kAudioAggregateDeviceNameKey: "DynamicNotch listener test",
                                          kAudioAggregateDeviceUIDKey: UUID().uuidString,
                                          kAudioAggregateDeviceIsPrivateKey: 1]
        var device = AudioObjectID(0)
        try #require(AudioHardwareCreateAggregateDevice(description as CFDictionary, &device) == noErr)
        try await Task.sleep(for: .milliseconds(300))
        try #require(AudioHardwareDestroyAggregateDevice(device) == noErr)
        try await Task.sleep(for: .milliseconds(300))
    }

    private func listener(_ count: @escaping @MainActor () -> Void) -> AudioListener {
        var address = AudioProperty.address(kAudioHardwarePropertyDevices)
        address.mElement = kAudioObjectPropertyElementWildcard
        return AudioListener(AudioObjectID(kAudioObjectSystemObject), address, handler: count)
    }

    @Test func aRemovedListenerStaysQuietAndTheOthersStillHear() async throws {
        var removedCalls = 0, keptCalls = 0
        var removed: AudioListener? = listener { removedCalls += 1 }
        let kept = listener { keptCalls += 1 }
        try await changeDeviceList()
        #expect(removedCalls > 0 && keptCalls > 0)

        removed = nil
        let (before, keptBefore) = (removedCalls, keptCalls)
        try await changeDeviceList()
        #expect(removedCalls == before && keptCalls > keptBefore)
        _ = (removed, kept)
    }
}
