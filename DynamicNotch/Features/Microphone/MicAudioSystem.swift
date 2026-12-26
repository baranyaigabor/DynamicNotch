import Foundation

/// One writable input property. Element 0 is the whole device, 1 and up its channels.
struct MicControl: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case mute, volume }
    var kind: Kind
    var element: UInt32
    /// The value at which this control lets nothing through.
    var silent: Float { kind == .mute ? 1 : 0 }
}

/// An input device as it is right now.
struct MicDevice: Equatable, Sendable {
    enum Kind: Sendable { case builtIn, hardware, virtual, aggregate }
    var uid: String
    var name: String
    var kind: Kind
    var channels = 1
    /// Current value of every control that can be written.
    var controls: [MicControl: Float] = [:]
    /// Devices an aggregate is made of.
    var members: [String] = []
    /// Some process has the device open, for recording or for playing.
    var isRunning = false
    /// Lowest level of each volume control in decibels, by element, where the driver tells.
    var decibelFloors: [UInt32: Float] = [:]
}

/// An app as CoreAudio sees it.
struct MicProcess: Equatable, Sendable {
    var pid: pid_t
    var bundleID: String
    /// Only needed when there is no bundle identifier.
    var path = ""
    var runsInput = false
    var runsOutput = false
    var inputDevices: [String] = []
}

/// `suspend` comes before the Mac sleeps. `resume` comes after it woke or the audio server restarted.
enum MicChange: Sendable { case processes, devices, suspend, resume }

/// The part of CoreAudio that muting needs, so that tests can stand in for it.
@MainActor
protocol MicAudioSystem: AnyObject {
    func devices() -> [MicDevice]
    func processes() -> [MicProcess]
    func defaultInput() -> String?
    func defaultOutput() -> String?
    @discardableResult func setDefaultInput(_ uid: String) -> Bool
    @discardableResult func write(_ value: Float, _ control: MicControl, of uid: String) -> Bool
    func isAlive(_ pid: pid_t) -> Bool
    func observe(_ handler: @escaping @MainActor (MicChange) -> Void)
    /// Only tells when a device comes or goes. Replaces `observe`.
    func observeArrivals(_ handler: @escaping @MainActor () -> Void)
    func stopObserving()
}

/// A single wake-up at a known moment.
@MainActor
protocol MicScheduling: AnyObject {
    var now: Duration { get }
    /// Replaces whatever was scheduled before.
    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void)
    func cancel()
}
