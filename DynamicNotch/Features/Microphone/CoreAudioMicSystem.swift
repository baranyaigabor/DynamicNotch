import AppKit
import CoreAudio

/// Reads and writes CoreAudio properties and nothing else. No device is ever opened, so macOS
/// asks for no microphone permission.
@MainActor
final class CoreAudioMicSystem: MicAudioSystem {
    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let input = kAudioObjectPropertyScopeInput

    private var handler: (@MainActor (MicChange) -> Void)?
    private var systemListeners: [AudioListener] = []
    private var deviceListeners: [AudioObjectID: [AudioListener]] = [:]
    private var processListeners: [AudioObjectID: [AudioListener]] = [:]
    private var sleepObservers: [NSObjectProtocol] = []
    /// Who a process object belongs to never changes, and asking is not free.
    private var identities: [AudioObjectID: (pid: pid_t, bundleID: String, path: String)] = [:]
    private var reportsProcesses = false

    // MARK: Watching

    func observe(_ handler: @escaping @MainActor (MicChange) -> Void) {
        stopObserving()
        self.handler = handler
        systemListeners = [
            listen(Self.system, kAudioHardwarePropertyDevices) { $0.devicesChanged() },
            listen(Self.system, kAudioHardwarePropertyDefaultInputDevice) { $0.handler?(.devices) },
            listen(Self.system, kAudioHardwarePropertyProcessObjectList) { $0.processesChanged() },
            // A restarted audio server forgets every listener, and possibly every mute.
            listen(Self.system, kAudioHardwarePropertyServiceRestarted) { $0.restart() },
        ]
        sleepObservers = [
            onWorkspace(NSWorkspace.willSleepNotification) { $0.handler?(.suspend) },
            onWorkspace(NSWorkspace.didWakeNotification) {
                $0.handler?(.resume)
                $0.devicesChanged()
                $0.processesChanged()
            },
        ]
        watchDevices()
        watchProcesses()
    }

    func observeArrivals(_ handler: @escaping @MainActor () -> Void) {
        stopObserving()
        systemListeners = [listen(Self.system, kAudioHardwarePropertyDevices) { _ in handler() }]
    }

    func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    func stopObserving() {
        handler = nil
        systemListeners = []
        deviceListeners = [:]
        processListeners = [:]
        identities = [:]
        sleepObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        sleepObservers = []
    }

    private func onWorkspace(_ name: Notification.Name, then: @escaping @MainActor (CoreAudioMicSystem) -> Void) -> NSObjectProtocol {
        NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { then(self) } }
        }
    }

    private func restart() {
        guard let handler else { return }
        observe(handler)
        handler(.resume)
    }

    private func listen(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        then: @escaping @MainActor (CoreAudioMicSystem) -> Void) -> AudioListener {
        var address = AudioProperty.address(selector, scope)
        // Channels report under their own element.
        address.mElement = kAudioObjectPropertyElementWildcard
        return AudioListener(object, address) { [weak self] in
            if let self { then(self) }
        }
    }

    private func devicesChanged() {
        watchDevices()
        handler?(.devices)
    }

    private func processesChanged() {
        watchProcesses()
        reportProcesses()
    }

    /// One change rings several listeners. One look at the process list answers all of them.
    private func reportProcesses() {
        guard !reportsProcesses else { return }
        reportsProcesses = true
        Task { [weak self] in
            self?.reportsProcesses = false
            self?.handler?(.processes)
        }
    }

    private func watchDevices() {
        let ids = Set(deviceIDs())
        deviceListeners = deviceListeners.filter { ids.contains($0.key) }
        for id in ids where deviceListeners[id] == nil {
            deviceListeners[id] = [
                listen(id, kAudioDevicePropertyMute, Self.input) { $0.handler?(.devices) },
                listen(id, kAudioDevicePropertyVolumeScalar, Self.input) { $0.handler?(.devices) },
                listen(id, kAudioDevicePropertyStreamConfiguration, Self.input) { $0.handler?(.devices) },
                // Also the only sign of an app that pauses its recording and keeps the device: macOS never
                // announces a change of `IsRunningInput` itself.
                listen(id, kAudioDevicePropertyDeviceIsRunningSomewhere) {
                    $0.handler?(.devices)
                    $0.reportProcesses()
                },
                listen(id, kAudioAggregateDevicePropertyActiveSubDeviceList) { $0.devicesChanged() },
            ]
        }
    }

    private func watchProcesses() {
        let ids = Set(AudioProperty.objects(Self.system, AudioProperty.address(kAudioHardwarePropertyProcessObjectList)))
        processListeners = processListeners.filter { ids.contains($0.key) }
        identities = identities.filter { ids.contains($0.key) }
        let selectors = [kAudioProcessPropertyIsRunning, kAudioProcessPropertyIsRunningInput,
                         kAudioProcessPropertyIsRunningOutput, kAudioProcessPropertyDevices]
        for id in ids where processListeners[id] == nil {
            processListeners[id] = selectors.map { selector in
                listen(id, selector, kAudioObjectPropertyScopeWildcard) { $0.reportProcesses() }
            }
        }
    }

    // MARK: Processes

    func processes() -> [MicProcess] {
        AudioProperty.objects(Self.system, AudioProperty.address(kAudioHardwarePropertyProcessObjectList)).compactMap { id in
            guard let who = identity(id) else { return nil }
            var process = MicProcess(pid: who.pid, bundleID: who.bundleID, path: who.path)
            process.runsInput = AudioProperty.get(id, AudioProperty.address(kAudioProcessPropertyIsRunningInput), UInt32(0)) == 1
            process.runsOutput = AudioProperty.get(id, AudioProperty.address(kAudioProcessPropertyIsRunningOutput), UInt32(0)) == 1
            if process.runsInput {
                process.inputDevices = AudioProperty.objects(id, AudioProperty.address(kAudioProcessPropertyDevices, Self.input))
                    .compactMap(Self.uid)
            }
            return process
        }
    }

    private func identity(_ id: AudioObjectID) -> (pid: pid_t, bundleID: String, path: String)? {
        if let known = identities[id] { return known }
        guard let pid = AudioProperty.get(id, AudioProperty.address(kAudioProcessPropertyPID), pid_t(0)) else { return nil }
        let bundleID = AudioProperty.string(id, kAudioProcessPropertyBundleID) ?? ""
        let identity = (pid: pid, bundleID: bundleID, path: bundleID.isEmpty ? Self.path(of: pid) : "")
        identities[id] = identity
        return identity
    }

    private static func path(of pid: pid_t) -> String {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return String(decoding: buffer.prefix(Int(max(length, 0))), as: UTF8.self)
    }

    // MARK: Devices

    func devices() -> [MicDevice] { deviceIDs().compactMap(device) }

    func defaultInput() -> String? {
        AudioProperty.get(Self.system, AudioProperty.address(kAudioHardwarePropertyDefaultInputDevice), AudioObjectID(0))
            .flatMap { $0 == 0 ? nil : Self.uid($0) }
    }

    func defaultOutput() -> String? { AudioProperty.defaultOutput.flatMap { Self.uid($0) } }

    func setDefaultInput(_ uid: String) -> Bool {
        guard let id = id(of: uid) else { return false }
        return AudioProperty.set(Self.system, AudioProperty.address(kAudioHardwarePropertyDefaultInputDevice), id)
    }

    func write(_ value: Float, _ control: MicControl, of uid: String) -> Bool {
        guard let id = id(of: uid) else { return false }
        let address = Self.address(control)
        return switch control.kind {
        case .mute: AudioProperty.set(id, address, UInt32(value))
        case .volume: AudioProperty.set(id, address, Float32(value))
        }
    }

    private static func uid(_ id: AudioObjectID) -> String? { AudioProperty.string(id, kAudioDevicePropertyDeviceUID) }

    private func id(of uid: String) -> AudioObjectID? { deviceIDs().first { Self.uid($0) == uid } }

    /// Every device, including members of an aggregate that are not listed on their own.
    private func deviceIDs() -> [AudioObjectID] {
        var ids = AudioProperty.objects(Self.system, AudioProperty.address(kAudioHardwarePropertyDevices))
        for member in ids.flatMap(members) where !ids.contains(member) { ids.append(member) }
        return ids
    }

    private func members(_ id: AudioObjectID) -> [AudioObjectID] {
        let address = AudioProperty.address(kAudioAggregateDevicePropertyActiveSubDeviceList)
        var probe = address
        return AudioObjectHasProperty(id, &probe) ? AudioProperty.objects(id, address) : []
    }

    private func device(_ id: AudioObjectID) -> MicDevice? {
        let channels = Self.inputChannels(id)
        guard channels > 0, let uid = Self.uid(id) else { return nil }
        let kind: MicDevice.Kind = switch AudioProperty.get(id, AudioProperty.address(kAudioDevicePropertyTransportType), UInt32(0)) {
        case kAudioDeviceTransportTypeBuiltIn: .builtIn
        case kAudioDeviceTransportTypeVirtual: .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: .aggregate
        // Unknown transports count as real: muting too much is the smaller mistake.
        default: .hardware
        }
        var device = MicDevice(uid: uid, name: AudioProperty.string(id, kAudioObjectPropertyName) ?? "Microphone",
                               kind: kind, channels: channels)
        if kind == .aggregate { device.members = members(id).compactMap(Self.uid) }
        device.isRunning = AudioProperty.get(id, AudioProperty.address(kAudioDevicePropertyDeviceIsRunningSomewhere), UInt32(0)) == 1
        for element in 0...UInt32(channels) {
            for control in [MicControl(kind: .mute, element: element), MicControl(kind: .volume, element: element)] {
                device.controls[control] = Self.value(of: control, on: id)
            }
            device.decibelFloors[element] = Self.decibelFloor(of: element, on: id)
        }
        return device
    }

    /// nil when the device has no such control or does not let it be written.
    private static func value(of control: MicControl, on id: AudioObjectID) -> Float? {
        var address = address(control), settable: DarwinBoolean = false
        guard AudioObjectHasProperty(id, &address),
              AudioObjectIsPropertySettable(id, &address, &settable) == noErr, settable.boolValue else { return nil }
        return switch control.kind {
        // Not `map(Float.init)`: that picks `Float(bitPattern:)`, and a muted device reads as 1e-45.
        case .mute: AudioProperty.get(id, address, UInt32(0)).map { $0 == 0 ? 0 : 1 }
        case .volume: AudioProperty.get(id, address, Float32(0))
        }
    }

    private static func decibelFloor(of element: UInt32, on id: AudioObjectID) -> Float? {
        var address = AudioProperty.address(kAudioDevicePropertyVolumeRangeDecibels, input)
        address.mElement = element
        return AudioProperty.get(id, address, AudioValueRange()).map { Float($0.mMinimum) }
    }

    private static func address(_ control: MicControl) -> AudioObjectPropertyAddress {
        var address = AudioProperty.address(control.kind == .mute ? kAudioDevicePropertyMute : kAudioDevicePropertyVolumeScalar, input)
        address.mElement = control.element
        return address
    }

    private static func inputChannels(_ id: AudioObjectID) -> Int {
        var address = AudioProperty.address(kAudioDevicePropertyStreamConfiguration, input), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, buffer) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
