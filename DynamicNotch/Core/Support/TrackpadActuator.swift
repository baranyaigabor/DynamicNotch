import Foundation

/// Strong pulses on every Force Touch trackpad, the built-in one and Magic Trackpads alike.
/// `NSHapticFeedbackManager` only has light taps and needs a finger on the trackpad, which an
/// alarm cannot expect. There is no public API for this; without the symbols nothing happens.
/// An actor, because opening the devices takes up to half a second.
actor TrackpadActuator {
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias DeviceID = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias Create = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias Simple = @convention(c) (CFTypeRef) -> Int32
    private typealias Actuate = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

    private nonisolated(unsafe) static let handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY)
    private static func load<T>(_ name: String, _ type: T.Type) -> T? { dlsym(handle, name).map { unsafeBitCast($0, to: type) } }
    private static let actuate = load("MTActuatorActuate", Actuate.self)
    private static let close = load("MTActuatorClose", Simple.self)
    /// The strongest of the built-in click patterns.
    private static let strong: Int32 = 6

    private var actuators: [CFTypeRef] = []

    /// Opens the trackpads that are connected right now and returns how many there are.
    @discardableResult func open() -> Int {
        guard actuators.isEmpty, let list = Self.load("MTDeviceCreateList", CreateList.self)?()?.takeRetainedValue(),
              let identify = Self.load("MTDeviceGetDeviceID", DeviceID.self),
              let create = Self.load("MTActuatorCreateFromDeviceID", Create.self),
              let open = Self.load("MTActuatorOpen", Simple.self) else { return actuators.count }
        actuators = (0..<CFArrayGetCount(list)).compactMap { index in
            var id: UInt64 = 0
            guard let device = CFArrayGetValueAtIndex(list, index), identify(device, &id) == 0,
                  let actuator = create(id)?.takeRetainedValue(), open(actuator) == 0 else { return nil }
            return actuator
        }
        return actuators.count
    }

    isolated deinit { for actuator in actuators { _ = Self.close?(actuator) } }

    /// False when a trackpad did not accept the pulse.
    @discardableResult func pulse() -> Bool {
        actuators.map { Self.actuate?($0, Self.strong, 0, 0, 0) == 0 }.allSatisfy { $0 }
    }
}
