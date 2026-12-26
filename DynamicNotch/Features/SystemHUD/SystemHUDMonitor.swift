import AppKit
import AudioToolbox
import CoreAudio
import IOBluetooth
import IOKit.ps

/// Volume, brightness, power and Bluetooth events. Everything here is a callback.
private struct DeviceBox: @unchecked Sendable {
    /// Only read on the main actor after the hop.
    let device: IOBluetoothDevice
}

@MainActor
final class SystemHUDMonitor: NSObject {
    var onEvent: ((HUDType) -> Void)?
    /// Whether the notch would show the change right now. If not, macOS keeps the key and shows its own display.
    var canShow: (() -> Bool)?
    private let keys = MediaKeyTap()

    func apply(volume: Bool, brightness: Bool, battery: Bool, bluetooth: Bool) {
        volume ? startVolume() : stopVolume()
        brightness ? startBrightness() : stopBrightness()
        battery ? startBattery() : stopBattery()
        bluetooth ? startBluetooth() : stopBluetooth()
        keys.onPress = { [weak self] in self?.pressed($0) ?? false }
        volume || brightness ? keys.start() : keys.stop()
    }

    // MARK: Keys

    /// Does what macOS would do. Returns false where only macOS can.
    private func pressed(_ press: MediaKeyPress) -> Bool {
        let isUp = press.key == .volumeUp || press.key == .brightnessUp
        switch press.key {
        case .brightnessUp, .brightnessDown:
            guard press.isDown else { return true }
            guard let display = brightnessDisplay, canShow?() == true, let api = DisplayServices.shared,
                  // With another adjustable display macOS decides which one the keys are for.
                  !NSScreen.screens.compactMap(\.displayID).contains(where: { $0 != display && api.canChange($0) }),
                  let level = api.brightness(display) else { return false }
            let next = MediaKeyPress.step(Double(level), up: isUp, fine: press.isFine)
            guard api.set(display, Float(next)) else { return false }
            lastBrightness = Float(next)
            onEvent?(.brightness(level: next))
            return true
        case .volumeUp, .volumeDown, .mute:
            guard press.isDown else { playFeedback(inverted: press.invertsSound); return true }
            guard deviceListener != nil, canShow?() == true, let device = AudioProperty.defaultOutput, let old = Self.volume(of: device),
                  AudioProperty.isSettable(device, Self.volumeAddress) else { return false }
            let canMute = AudioProperty.isSettable(device, Self.muteAddress)
            var new = old
            if press.key == .mute {
                guard canMute else { return false }
                if press.isRepeat { return true }
                new.muted.toggle()
            } else {
                new = (MediaKeyPress.step(old.level, up: isUp, fine: press.isFine), false)
                guard AudioProperty.set(device, Self.volumeAddress, Float32(new.level)) else { return false }
            }
            if canMute, new.muted != old.muted { AudioProperty.set(device, Self.muteAddress, UInt32(new.muted ? 1 : 0)) }
            // Shown here, also at both ends where nothing changes. The listener then finds nothing new.
            lastVolume = new
            onEvent?(.volume(level: new.level, muted: new.muted || new.level == 0))
            return true
        }
    }

    #if DEBUG
    func setKeys(_ isOn: Bool) { isOn ? keys.start() : keys.stop() }
    var levels: String {
        let volume = AudioProperty.defaultOutput.flatMap(Self.volume)?.level ?? -1
        let brightness = brightnessDisplay.flatMap { DisplayServices.shared?.brightness($0) } ?? -1
        return String(format: "v%.3f b%.3f", volume, brightness)
    }
    #endif

    private lazy var feedback = NSSound(contentsOfFile: "/System/Library/LoginPlugins/BezelServices.loginPlugin/Contents/Resources/volume.aiff", byReference: true)

    /// "Play feedback when volume is changed" in System Settings.
    private func playFeedback(inverted: Bool) {
        let isOn = UserDefaults.standard.integer(forKey: "com.apple.sound.beep.feedback") == 1
        guard isOn != inverted, lastVolume?.muted == false else { return }
        feedback?.stop()
        feedback?.play()
    }

    // MARK: Volume

    private var deviceListener: AudioListener?
    private var volumeListeners: [AudioListener] = []
    private var lastVolume: (level: Double, muted: Bool)?
    private static let volumeAddress = AudioProperty.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioObjectPropertyScopeOutput)
    private static let muteAddress = AudioProperty.address(kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput)

    private func startVolume() {
        guard deviceListener == nil else { return }
        deviceListener = AudioListener(AudioObjectID(kAudioObjectSystemObject),
                                       AudioProperty.address(kAudioHardwarePropertyDefaultOutputDevice)) { [weak self] in self?.observeOutput() }
        observeOutput()
    }

    private func stopVolume() { deviceListener = nil; volumeListeners = [] }

    /// Switching devices changes the level too, but that is not a volume key press.
    private func observeOutput() {
        volumeListeners = []
        lastVolume = nil
        guard let device = AudioProperty.defaultOutput else { return }
        lastVolume = Self.volume(of: device)
        volumeListeners = [Self.volumeAddress, Self.muteAddress].map { address in
            AudioListener(device, address) { [weak self] in self?.volumeChanged(device) }
        }
    }

    private static func volume(of device: AudioObjectID) -> (level: Double, muted: Bool)? {
        guard let level = AudioProperty.get(device, volumeAddress, Float32(0)) else { return nil }
        return (Double(level), AudioProperty.get(device, muteAddress, UInt32(0)) == 1)
    }

    private func volumeChanged(_ device: AudioObjectID) {
        guard let new = Self.volume(of: device) else { return }
        if let lastVolume, abs(lastVolume.level - new.level) < 0.001, lastVolume.muted == new.muted { return }
        lastVolume = new
        onEvent?(.volume(level: new.level, muted: new.muted || new.level == 0))
    }

    // MARK: Brightness

    private static weak var brightnessTarget: SystemHUDMonitor?
    private var brightnessDisplay: CGDirectDisplayID?
    private var lastBrightness: Float = -1

    private func startBrightness() {
        guard brightnessDisplay == nil, let api = DisplayServices.shared else { return }
        guard let display = NSScreen.screens.compactMap(\.displayID).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return }
        brightnessDisplay = display
        lastBrightness = api.brightness(display) ?? -1
        Self.brightnessTarget = self
        api.register(display) { _, _, _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { SystemHUDMonitor.brightnessTarget?.brightnessChanged() } }
        }
    }

    private func stopBrightness() {
        guard let display = brightnessDisplay else { return }
        DisplayServices.shared?.unregister(display)
        brightnessDisplay = nil
    }

    /// The ambient light sensor moves in tiny steps, the keys in sixteenths.
    private func brightnessChanged() {
        guard let display = brightnessDisplay, let new = DisplayServices.shared?.brightness(display) else { return }
        let step = abs(new - lastBrightness)
        lastBrightness = new
        if step > 0.012 { onEvent?(.brightness(level: Double(new))) }
    }

    // MARK: Battery

    struct PowerState: Equatable { var percent: Int; var charging: Bool; var pluggedIn: Bool }
    private var powerSource: CFRunLoopSource?
    private var lastPower: PowerState?

    private func startBattery() {
        guard powerSource == nil else { return }
        lastPower = Self.readPower()
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<SystemHUDMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.powerChanged() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSource = source
    }

    private func stopBattery() {
        guard let powerSource else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes)
        self.powerSource = nil
    }

    private static func readPower() -> PowerState? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String: Any],
                  info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let current = info[kIOPSCurrentCapacityKey] as? Int, let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            return PowerState(percent: current * 100 / maximum, charging: info[kIOPSIsChargingKey] as? Bool ?? false,
                              pluggedIn: info[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    nonisolated static func shouldAnnounce(_ old: PowerState?, _ new: PowerState) -> Bool {
        guard let old else { return false }
        if old.pluggedIn != new.pluggedIn { return true }
        return !new.pluggedIn && [20, 10, 5].contains { old.percent > $0 && new.percent <= $0 }
    }

    private func powerChanged() {
        guard let new = Self.readPower() else { return }
        if Self.shouldAnnounce(lastPower, new) {
            onEvent?(.battery(percent: new.percent, charging: new.charging, pluggedIn: new.pluggedIn))
        }
        lastPower = new
    }

    // MARK: Bluetooth

    private var connectToken: IOBluetoothUserNotification?
    private var disconnectTokens: [String: IOBluetoothUserNotification] = [:]
    private var bluetoothStart = Date.distantPast

    private func startBluetooth() {
        guard connectToken == nil else { return }
        bluetoothStart = .now
        connectToken = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:)))
    }

    private func stopBluetooth() {
        connectToken?.unregister()
        connectToken = nil
        disconnectTokens.values.forEach { $0.unregister() }
        disconnectTokens = [:]
    }

    /// IOBluetooth calls these on its own queue. They only hop to the main actor.
    @objc nonisolated private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let box = DeviceBox(device: device)
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.connected(box.device) } }
    }

    @objc nonisolated private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let box = DeviceBox(device: device)
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.disconnected(box.device) } }
    }

    private func connected(_ device: IOBluetoothDevice) {
        guard let address = device.addressString, disconnectTokens[address] == nil else { return }
        disconnectTokens[address] = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:)))
        // Registration replays devices that were already connected.
        if Date.now.timeIntervalSince(bluetoothStart) > 3 { announce(device, connected: true) }
    }

    private func disconnected(_ device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        disconnectTokens.removeValue(forKey: address)?.unregister()
        announce(device, connected: false)
    }

    private func announce(_ device: IOBluetoothDevice, connected: Bool) {
        let name = device.name ?? "Bluetooth device"
        let isAudio = device.deviceClassMajor == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio)
        let symbol = name.localizedCaseInsensitiveContains("airpods") ? "airpods" : isAudio ? "headphones" : "dot.radiowaves.left.and.right"
        onEvent?(.bluetooth(name: name, symbol: symbol, battery: connected ? Self.battery(of: device) : nil, connected: connected))
    }

    /// Undocumented properties, so each one is checked before it is read.
    private static func battery(of device: IOBluetoothDevice) -> Int? {
        func read(_ key: String) -> Int? {
            guard device.responds(to: NSSelectorFromString(key)), let value = device.value(forKey: key) as? Int, (1...100).contains(value) else { return nil }
            return value
        }
        return [read("batteryPercentLeft"), read("batteryPercentRight")].compactMap(\.self).min()
            ?? read("batteryPercentSingle") ?? read("batteryPercentCombined")
    }
}

/// Private DisplayServices functions, loaded at run time so a missing symbol only disables the HUD.
@MainActor
private struct DisplayServices {
    typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias Register = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?, CFNotificationCallback) -> Int32
    typealias Unregister = @convention(c) (CGDirectDisplayID, UnsafeRawPointer?) -> Int32
    typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    typealias CanChange = @convention(c) (CGDirectDisplayID) -> Bool

    static let shared: DisplayServices? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let get = dlsym(handle, "DisplayServicesGetBrightness"),
              let register = dlsym(handle, "DisplayServicesRegisterForBrightnessChangeNotifications"),
              let unregister = dlsym(handle, "DisplayServicesUnregisterForBrightnessChangeNotifications") else { return nil }
        return DisplayServices(get: unsafeBitCast(get, to: Get.self), add: unsafeBitCast(register, to: Register.self),
                               remove: unsafeBitCast(unregister, to: Unregister.self),
                               write: dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) },
                               changeable: dlsym(handle, "DisplayServicesCanChangeBrightness").map { unsafeBitCast($0, to: CanChange.self) })
    }()

    let get: Get
    let add: Register
    let remove: Unregister
    let write: Set?
    let changeable: CanChange?

    func set(_ display: CGDirectDisplayID, _ level: Float) -> Bool { write?(display, level) == 0 }
    func canChange(_ display: CGDirectDisplayID) -> Bool { changeable?(display) ?? false }
    private func observer(_ display: CGDirectDisplayID) -> UnsafeRawPointer? { UnsafeRawPointer(bitPattern: UInt(display)) }
    func brightness(_ display: CGDirectDisplayID) -> Float? { var value: Float = 0; return get(display, &value) == 0 ? value : nil }
    func register(_ display: CGDirectDisplayID, _ callback: CFNotificationCallback) { _ = add(display, observer(display), callback) }
    func unregister(_ display: CGDirectDisplayID) { _ = remove(display, observer(display)) }
}
