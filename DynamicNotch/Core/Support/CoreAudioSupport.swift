import CoreAudio
import Foundation

/// Typed access to CoreAudio object properties.
enum AudioProperty {
    static func address(_ selector: AudioObjectPropertySelector,
                        _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static func get<T: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ initial: T) -> T? {
        var address = address, value = initial, size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectHasProperty(object, &address),
              AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    @discardableResult
    static func set<T: BitwiseCopyable>(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, _ value: T) -> Bool {
        var address = address, value = value
        return AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value) == noErr
    }

    static func isSettable(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Bool {
        var address = address, settable = DarwinBoolean(false)
        return AudioObjectHasProperty(object, &address) && AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    static func objects(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> [AudioObjectID] {
        var address = address, size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = address(selector), size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /// Seconds between the player and the ear, as the output device reports it. About 0.03 for speakers, more for
    /// Bluetooth. AirPlay reports whole seconds, which its players already account for.
    static var outputLatency: Double {
        guard let device = defaultOutput, let rate = get(device, address(kAudioDevicePropertyNominalSampleRate), Float64(0)), rate > 0 else { return 0 }
        let output = kAudioObjectPropertyScopeOutput
        let frames = [kAudioDevicePropertyLatency, kAudioDevicePropertySafetyOffset, kAudioDevicePropertyBufferFrameSize]
            .compactMap { get(device, address($0, output), UInt32(0)) }
        let stream = objects(device, address(kAudioDevicePropertyStreams, output)).first.flatMap { get($0, address(kAudioStreamPropertyLatency), UInt32(0)) } ?? 0
        let seconds = Double(frames.reduce(stream, +)) / rate
        return seconds < 0.5 ? seconds : 0
    }

    static var defaultOutput: AudioObjectID? {
        AudioProperty.get(AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice), AudioObjectID(0))
            .flatMap { $0 == 0 ? nil : $0 }
    }
}

/// A CoreAudio property listener that is removed together with its owner.
///
/// Built on the C function API: `AudioObjectRemovePropertyListenerBlock` reports success and
/// keeps calling the block. CoreAudio is handed a number instead of a pointer, so a callback
/// that arrives late finds no handler and is dropped.
@MainActor
final class AudioListener {
    private static var handlers: [Int: @MainActor () -> Void] = [:]
    private static var lastToken = 0

    /// Called on whatever thread CoreAudio likes.
    private nonisolated static let callback: AudioObjectPropertyListenerProc = { _, _, _, context in
        let token = Int(bitPattern: context)
        DispatchQueue.main.async { MainActor.assumeIsolated { AudioListener.handlers[token]?() } }
        return noErr
    }

    private let object: AudioObjectID
    private var address: AudioObjectPropertyAddress
    private let token: Int

    init(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, handler: @escaping @MainActor () -> Void) {
        self.object = object
        self.address = address
        Self.lastToken += 1
        token = Self.lastToken
        Self.handlers[token] = handler
        AudioObjectAddPropertyListener(object, &self.address, Self.callback, UnsafeMutableRawPointer(bitPattern: token))
    }

    isolated deinit {
        AudioObjectRemovePropertyListener(object, &address, Self.callback, UnsafeMutableRawPointer(bitPattern: token))
        Self.handlers[token] = nil
    }
}
