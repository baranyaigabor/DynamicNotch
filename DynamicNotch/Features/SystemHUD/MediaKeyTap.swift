import AppKit

/// A press of one of the volume or brightness keys.
struct MediaKeyPress: Equatable, Sendable {
    enum Key: Int, Sendable { case volumeUp = 0, volumeDown = 1, brightnessUp = 2, brightnessDown = 3, mute = 7 }

    var key: Key
    var isDown: Bool
    var isRepeat = false
    /// Shift and Option together: a quarter of a step, as in macOS.
    var isFine = false
    /// Shift alone turns the feedback sound around, as in macOS.
    var invertsSound = false

    /// Nil for everything that stays with macOS: other keys, and combinations that open System Settings.
    init?(data: Int, modifiers: NSEvent.ModifierFlags) {
        guard let key = Key(rawValue: (data >> 16) & 0xFFFF) else { return nil }
        let flags = modifiers.intersection([.shift, .option, .command, .control])
        guard flags.isEmpty || flags == .shift || flags == [.shift, .option] else { return nil }
        self.key = key
        isDown = (data >> 8) & 0xFF == 0xA
        isRepeat = data & 1 == 1
        isFine = flags == [.shift, .option]
        invertsSound = flags == .shift
    }

    /// The next of 16 steps, or of 64 fine ones. Lands on the grid, wherever the level was before.
    static func step(_ level: Double, up: Bool, fine: Bool) -> Double {
        let steps: Double = fine ? 64 : 16, position = level * steps
        let next = up ? (position + 0.01).rounded(.down) + 1 : (position - 0.01).rounded(.up) - 1
        return min(1, max(0, next / steps))
    }
}

/// Takes the volume and brightness keys before macOS sees them, so that it does not draw its own
/// display next to the notch. Only asks for these special keys: typing never comes through here.
@MainActor
final class MediaKeyTap {
    /// Returns false to leave the press to macOS.
    var onPress: ((MediaKeyPress) -> Bool)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    /// Keys whose press was taken. Their release has to be taken too.
    private var held: Set<MediaKeyPress.Key> = []

    /// Does nothing without Accessibility access. Called again when it is granted.
    func start() {
        guard tap == nil else { return }
        let systemDefined = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<MediaKeyTap>.fromOpaque(context).takeUnretainedValue()
            // macOS switches a tap off when an answer took too long.
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                MainActor.assumeIsolated { owner.resume() }
                return Unmanaged.passUnretained(event)
            }
            // Subtype 8 are the special keys, the others are for instance mouse buttons.
            guard let key = NSEvent(cgEvent: event), key.type == .systemDefined, key.subtype.rawValue == 8 else { return Unmanaged.passUnretained(event) }
            let data = key.data1, modifiers = key.modifierFlags
            let taken = MainActor.assumeIsolated { MediaKeyPress(data: data, modifiers: modifiers).map(owner.take) ?? false }
            return taken ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: systemDefined, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        (self.tap, self.source) = (tap, source)
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        CFMachPortInvalidate(tap)
        (self.tap, source) = (nil, nil)
        held = []
    }

    private func resume() { if let tap { CGEvent.tapEnable(tap: tap, enable: true) } }

    func take(_ press: MediaKeyPress) -> Bool {
        if !press.isDown {
            guard held.remove(press.key) != nil else { return false }
            _ = onPress?(press)
            return true
        }
        // A key macOS already has stays with macOS until it is released.
        if press.isRepeat, !held.contains(press.key) { return false }
        guard onPress?(press) == true else { return false }
        held.insert(press.key)
        return true
    }
}
