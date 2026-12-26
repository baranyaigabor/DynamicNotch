import CoreAudio
import CoreMediaIO
import Foundation

/// Camera, microphone and screen recording state. Reads only "in use" flags,
/// never opens a device, so no camera or microphone permission is involved.
@MainActor
final class PrivacyMonitor {
    var onChange: ((Activity.Kind, Activity?) -> Void)?
    /// Separate, because macOS shows this one in the menu bar as well.
    var watchesScreen = false {
        didSet {
            guard watchesScreen != oldValue else { return }
            if watchesScreen { ScreenWatcher.shared.start() } else { ScreenWatcher.shared.stop(); report(.recording, active: false) }
        }
    }
    private var running = false
    private var cameraListeners: [CameraListener] = []
    private var cameraListListener: CameraListener?
    private var processListListener: AudioListener?
    private var processListeners: [AudioObjectID: AudioListener] = [:]
    private var deviceListListener: AudioListener?
    private var deviceListeners: [AudioListener] = []
    private var since: [Activity.Kind: Date] = [:]

    private static let audioSystem = AudioObjectID(kAudioObjectSystemObject)
    private static let cameraSystem = CMIOObjectID(kCMIOObjectSystemObject)

    init() { ScreenWatcher.shared.onChange = { [weak self] in self?.report(.recording, active: $0) } }

    func start() {
        guard !running else { return }
        running = true
        cameraListListener = CameraListener(Self.cameraSystem, CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices)) { [weak self] in self?.reloadCameras() }
        reloadCameras()
        processListListener = AudioListener(Self.audioSystem, AudioProperty.address(kAudioHardwarePropertyProcessObjectList)) { [weak self] in self?.reloadAudioProcesses() }
        reloadAudioProcesses()
        deviceListListener = AudioListener(Self.audioSystem, AudioProperty.address(kAudioHardwarePropertyDevices)) { [weak self] in self?.reloadAudioDevices() }
        reloadAudioDevices()
    }

    func stop() {
        guard running else { return }
        running = false
        cameraListeners = []
        cameraListListener = nil
        processListListener = nil
        processListeners = [:]
        deviceListListener = nil
        deviceListeners = []
        for kind in [Activity.Kind.camera, .microphone] { report(kind, active: false) }
    }

    private func report(_ kind: Activity.Kind, active: Bool) {
        guard active != (since[kind] != nil) else { return }
        since[kind] = active ? .now : nil
        onChange?(kind, active ? Activity(kind: kind, startedAt: since[kind]) : nil)
    }

    // MARK: Camera

    private func reloadCameras() {
        let devices = CameraListener.devices()
        cameraListeners = devices.map { device in
            CameraListener(device, CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)) { [weak self] in self?.cameraChanged() }
        }
        cameraChanged()
    }

    private func cameraChanged() { report(.camera, active: CameraListener.devices().contains(where: CameraListener.isRunning)) }

    // MARK: Microphone

    /// Per-process input state. A device flag could not tell a headset's output from its microphone.
    /// macOS never announces a change of `IsRunningInput`, but the input devices of the process
    /// change at the same moment.
    private func reloadAudioProcesses() {
        let ids = Set(AudioProperty.objects(Self.audioSystem, AudioProperty.address(kAudioHardwarePropertyProcessObjectList)))
        processListeners = processListeners.filter { ids.contains($0.key) }
        for id in ids where processListeners[id] == nil && !Self.isSystemListener(id) {
            processListeners[id] = AudioListener(id, AudioProperty.address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeInput)) { [weak self] in self?.microphoneChanged() }
        }
        microphoneChanged()
    }

    /// Second signal, for an app that pauses its recording but keeps the device.
    private func reloadAudioDevices() {
        let devices = AudioProperty.objects(Self.audioSystem, AudioProperty.address(kAudioHardwarePropertyDevices))
        let inputs = devices.filter { !AudioProperty.objects($0, AudioProperty.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeInput)).isEmpty }
        deviceListeners = inputs.map { device in
            AudioListener(device, AudioProperty.address(kAudioDevicePropertyDeviceIsRunningSomewhere)) { [weak self] in self?.microphoneChanged() }
        }
        microphoneChanged()
    }

    private func microphoneChanged() {
        let address = AudioProperty.address(kAudioProcessPropertyIsRunningInput)
        report(.microphone, active: processListeners.keys.contains { AudioProperty.get($0, address, UInt32(0)) == 1 })
    }

    /// "Hey Siri" and its helper open the microphone whenever the Mac plays a sound.
    /// macOS does not show that as microphone use, so neither does the notch.
    nonisolated static let systemListeners: Set<String> = ["corespeechd", "corespeechd_system", "historicalaudiod"]

    private static func isSystemListener(_ id: AudioObjectID) -> Bool {
        guard let pid = AudioProperty.get(id, AudioProperty.address(kAudioProcessPropertyPID), pid_t(0)) else { return false }
        // The path is readable for processes of other users too, the name is not.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return systemListeners.contains(URL(filePath: String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)).lastPathComponent)
    }
}

@MainActor
private final class CameraListener {
    private let object: CMIOObjectID
    private var address: CMIOObjectPropertyAddress
    private let block: CMIOObjectPropertyListenerBlock

    init(_ object: CMIOObjectID, _ selector: CMIOObjectPropertySelector, handler: @escaping @MainActor () -> Void) {
        self.object = object
        address = Self.address(selector)
        block = { _, _ in MainActor.assumeIsolated { handler() } }
        CMIOObjectAddPropertyListenerBlock(object, &address, .main, block)
    }

    isolated deinit { CMIOObjectRemovePropertyListenerBlock(object, &address, .main, block) }

    private static func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: selector, mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementWildcard))
    }

    static func devices() -> [CMIOObjectID] {
        var address = CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
                                                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
                                                mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0, used: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }

    static func isRunning(_ device: CMIOObjectID) -> Bool {
        var address = address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        var value: UInt32 = 0, used: UInt32 = 0
        let status = CMIOObjectGetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &value)
        return status == noErr && value != 0
    }
}

/// WindowServer tells when someone starts or stops watching the screen. There is no
/// public API for this. Without the symbols the indicator simply never appears.
@MainActor
private final class ScreenWatcher {
    static let shared = ScreenWatcher()
    var onChange: ((Bool) -> Void)?

    private typealias Callback = @convention(c) (UInt32, UnsafeMutableRawPointer?, UInt32, UnsafeMutableRawPointer?) -> Void
    private typealias Register = @convention(c) (Callback, UInt32, UnsafeMutableRawPointer?) -> Int32
    private typealias IsPresent = @convention(c) () -> Bool
    private static let started: UInt32 = 1502, stopped: UInt32 = 1503

    private let isPresent: IsPresent?
    private let register: Register?
    private let unregister: Register?
    private var active = false
    private let callback: Callback = { _, _, _, _ in
        DispatchQueue.main.async { MainActor.assumeIsolated { ScreenWatcher.shared.update() } }
    }

    private init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: type) } }
        isPresent = load("CGSIsScreenWatcherPresent", IsPresent.self)
        register = load("CGSRegisterNotifyProc", Register.self)
        unregister = load("CGSRemoveNotifyProc", Register.self)
    }

    func start() {
        guard !active, let register else { return }
        active = true
        for event in [Self.started, Self.stopped] { _ = register(callback, event, nil) }
        update()
    }

    func stop() {
        guard active else { return }
        active = false
        for event in [Self.started, Self.stopped] { _ = unregister?(callback, event, nil) }
    }

    private func update() { if active, let isPresent { onChange?(isPresent()) } }
}
