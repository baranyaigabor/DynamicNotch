#if DEBUG
import AppKit

/// `-events YES` prints every window server event and every trackpad swipe macOS acts on.
@MainActor
enum EventProbe {
    private typealias Callback = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
    private typealias Register = @convention(c) (Int32, Callback, UInt32, UnsafeMutableRawPointer?) -> Int32
    nonisolated static func log(_ text: String) {
        var time = timeval(); gettimeofday(&time, nil)
        var local = tm(); localtime_r(&time.tv_sec, &local)
        print(String(format: "EV %02d:%02d:%02d.%03d ", local.tm_hour, local.tm_min, local.tm_sec, time.tv_usec / 1000) + text)
    }
    private static let callback: Callback = { event, data, length, _, _ in
        let bytes = data.map { Data(bytes: $0, count: min(length, 24)).map { String(format: "%02x", $0) }.joined() } ?? ""
        EventProbe.log("SLS \(event) \(bytes)")
    }
    static func start() {
        setlinebuf(stdout)
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        let connection = unsafeBitCast(dlsym(handle, "SLSMainConnectionID"), to: (@convention(c) () -> Int32).self)()
        let register = unsafeBitCast(dlsym(handle, "SLSRegisterConnectionNotifyProc"), to: Register.self)
        for event in UInt32(100)...2200 where event != 1325 && event != 1326 && event != 125 { _ = register(connection, callback, event, nil) }
        let mask: CGEventMask = 1 << 29 | 1 << 30
        let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, type, event, _ in
            let kind = event.getIntegerValueField(CGEventField(rawValue: 110)!)
            if type.rawValue == 30 || kind == 23 {
                EventProbe.log("TAP \(type.rawValue) " + [110, 123, 124, 129, 130, 132, 134, 138, 165].map { "\($0)=\(event.getDoubleValueField(CGEventField(rawValue: UInt32($0))!))" }.joined(separator: " "))
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: nil)
        log("tap \(tap != nil), trusted \(AXIsProcessTrusted())")
        if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) }
    }
}
#endif
