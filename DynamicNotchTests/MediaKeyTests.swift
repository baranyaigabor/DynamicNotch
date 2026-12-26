import AppKit
import Testing
@testable import DynamicNotch

@MainActor
struct MediaKeyTests {
    private func press(_ key: Int, down: Bool = true, repeats: Bool = false, _ modifiers: NSEvent.ModifierFlags = []) -> MediaKeyPress? {
        MediaKeyPress(data: key << 16 | (down ? 0xA : 0xB) << 8 | (repeats ? 1 : 0), modifiers: modifiers)
    }

    @Test func readsTheKeys() {
        #expect(press(0)?.key == .volumeUp && press(1)?.key == .volumeDown && press(7)?.key == .mute)
        #expect(press(2)?.key == .brightnessUp && press(3)?.key == .brightnessDown)
        #expect(press(0)?.isDown == true && press(0, down: false)?.isDown == false && press(0, repeats: true)?.isRepeat == true)
        // Play, next and previous stay with macOS.
        for other in [16, 17, 18, 19, 20] { #expect(press(other) == nil) }
    }

    @Test func leavesShortcutsOfTheSystemAlone() {
        #expect(press(0, .option) == nil && press(2, .control) == nil && press(0, .command) == nil)
        #expect(press(0, [.shift, .option])?.isFine == true)
        #expect(press(0, .shift)?.invertsSound == true && press(0, .shift)?.isFine == false)
        #expect(press(0, .capsLock) != nil)
    }

    @Test(arguments: [
        (0.5, true, false, 0.5625), (0.5, false, false, 0.4375), (0.52, true, false, 0.5625), (0.52, false, false, 0.5),
        (0.0, false, false, 0.0), (1.0, true, false, 1.0), (0.98, true, false, 1.0), (0.5, true, true, 0.515625),
        (0.18750001, true, false, 0.25), (0.18749999, false, false, 0.125),
    ]) func stepsLandOnTheGrid(level: Double, up: Bool, fine: Bool, expected: Double) {
        #expect(abs(MediaKeyPress.step(level, up: up, fine: fine) - expected) < 0.0001)
    }

    @Test func aReleaseGoesWhereThePressWent() throws {
        let tap = MediaKeyTap()
        var accepts = false
        tap.onPress = { _ in accepts }
        let down = try #require(press(0)), again = try #require(press(0, repeats: true)), up = try #require(press(0, down: false))
        #expect(!tap.take(down))
        accepts = true
        // macOS has this press, so it also gets the rest of it.
        #expect(!tap.take(again) && !tap.take(up))
        #expect(tap.take(down) && tap.take(again) && tap.take(up))
        #expect(!tap.take(up))
    }
}
