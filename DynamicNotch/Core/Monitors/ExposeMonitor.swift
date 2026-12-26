import AppKit

/// Knows when Mission Control or the windows of one app are spread out. WindowManager then covers each
/// display with a window of its own, and the window server tells when windows come and go. There is no
/// public API for this. Without the symbols, or if that window changes, the notch just stays where it is.
@MainActor
final class ExposeMonitor {
    /// True right as it opens, false once all windows are back in place.
    var onChange: ((Bool) -> Void)?
    private(set) var isOpen = false
    private var isRunning = false
    private var covers: Set<CGWindowID> = []
    private var closing: Task<Void, Never>?

    private static let layer = 19
    private static let appeared: UInt32 = 1325, vanished: UInt32 = 1326

    /// What the window server sends along: the space and the window.
    private struct Payload { var space: UInt64; var window: UInt32 }
    private typealias Callback = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
    private typealias Register = @convention(c) (Int32, Callback, UInt32, UnsafeMutableRawPointer?) -> Int32
    private typealias Connection = @convention(c) () -> Int32

    private static weak var current: ExposeMonitor?
    private static let callback: Callback = { event, data, length, _, _ in
        guard let data, length >= 12 else { return }
        let window = data.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
        DispatchQueue.main.async { MainActor.assumeIsolated { ExposeMonitor.current?.changed(window, appeared: event == ExposeMonitor.appeared) } }
    }

    /// Registered once and kept: the events are rare, and there is one monitor.
    private static let isRegistered: Bool = {
        let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let main = dlsym(handle, "SLSMainConnectionID"), let register = dlsym(handle, "SLSRegisterConnectionNotifyProc") else { return false }
        let connection = unsafeBitCast(main, to: Connection.self)(), add = unsafeBitCast(register, to: Register.self)
        return [appeared, vanished].allSatisfy { add(connection, callback, $0, nil) == 0 }
    }()

    func start() {
        guard !isRunning, Self.isRegistered else { return }
        isRunning = true
        Self.current = self
        // It may be open already.
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        covers = Set(windows.filter(Self.isCover).compactMap { $0[kCGWindowNumber as String] as? CGWindowID })
        update()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        covers = []
        update()
    }

    private func changed(_ window: CGWindowID, appeared: Bool) {
        guard isRunning else { return }
        if appeared {
            // Asks about this one window only, so that new windows of other apps cost next to nothing.
            let ids = [UnsafeRawPointer(bitPattern: UInt(window))]
            let list = ids.withUnsafeBufferPointer { CFArrayCreate(nil, UnsafeMutablePointer(mutating: $0.baseAddress), 1, nil) }
            guard let info = (CGWindowListCreateDescriptionFromArray(list) as? [[String: Any]])?.first, Self.isCover(info) else { return }
            covers.insert(window)
        } else {
            guard covers.remove(window) != nil else { return }
        }
        update()
    }

    private func update() {
        closing?.cancel()
        if !covers.isEmpty { return set(true) }
        guard isRunning else { return set(false) }
        // Coming from a full screen the first window is replaced at once by another.
        closing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            if !Task.isCancelled { self?.set(false) }
        }
    }

    private func set(_ open: Bool) {
        guard open != isOpen else { return }
        isOpen = open
        onChange?(open)
    }

    /// The whole display, so that previews for tiling a window do not count.
    private static func isCover(_ info: [String: Any]) -> Bool {
        guard info[kCGWindowLayer as String] as? Int == layer, info[kCGWindowOwnerName as String] as? String == "WindowManager",
              let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }) else { return false }
        return NSScreen.screens.compactMap(\.displayID).contains { CGDisplayBounds($0).insetBy(dx: 1, dy: 1).intersection(bounds) == CGDisplayBounds($0).insetBy(dx: 1, dy: 1) }
    }
}
