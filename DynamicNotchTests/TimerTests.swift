import AVFoundation
import Foundation
import Testing
@testable import DynamicNotch

@MainActor
struct TimerTests {
    private func wait(until condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func ringsUntilStopped() async {
        let timer = TimerService()
        var rings: [Bool] = [], last: Activity?
        timer.onRing = { rings.append($0) }
        timer.onChange = { last = $0 }
        timer.start(seconds: 0.02)
        #expect(rings.isEmpty && last?.isRinging == false)
        await wait { timer.isFinished }
        #expect(rings == [true] && last?.isRinging == true && timer.isActive)
        timer.cancel()
        #expect(rings == [true, false] && last == nil && !timer.isActive)
    }

    @Test func repeatUsesTheFullLengthEvenAfterAPause() async {
        let timer = TimerService()
        timer.start(seconds: 90)
        timer.pause()
        timer.resume()
        #expect(timer.duration == 90)
        timer.start(seconds: 0.02)
        await wait { timer.isFinished }
        var rings: [Bool] = []
        timer.onRing = { rings.append($0) }
        timer.restart()
        #expect(rings == [false] && !timer.isFinished && timer.endsAt != nil && timer.duration == 0.02)
        timer.cancel()
    }

    @Test func cancelledTimerNeverRings() async {
        let timer = TimerService()
        var rang = false
        timer.onRing = { _ in rang = true }
        timer.start(seconds: 0.05)
        timer.cancel()
        try? await Task.sleep(for: .milliseconds(150))
        #expect(!rang)
    }

    @Test func zeroLengthDoesNotStart() {
        let timer = TimerService()
        timer.start(seconds: 0)
        #expect(!timer.isActive)
    }

    @Test(arguments: [0, 59, 60, 3_661, 86_399]) func lengthSplitsAndJoins(seconds: Int) {
        #expect(TimerLength(seconds: seconds).total == seconds)
    }

    @Test func lengthIsClampedToADay() { #expect(TimerLength(seconds: 90_000).total == 86_399 && TimerLength(seconds: -5).total == 0) }

    @Test func wheelReadsTheRowInTheMiddle() {
        for row in [1, 6_000, 12_059] {
            let middle = NumberWheel.offset(of: row) + NumberWheel.rowHeight * 1.5
            #expect(NumberWheel.row(atMiddle: middle) == row)
        }
    }

    @Test func ringingTimerComesFirstAndOpensItsPanel() {
        let ringing = Activity(kind: .timer, isRinging: true), recording = Activity(kind: .recording)
        #expect(NotchStateMachine.resolve(docked: false, expanded: nil, hud: nil, activities: [recording, ringing])
            == .split(primary: ringing, secondary: recording))
        let machine = NotchStateMachine(geometry: NotchGeometry(mode: .island, screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), restingSize: CGSize(width: 120, height: 28)))
        machine.expand(.shelf)
        machine.collapse()
        machine.setActivities([ringing])
        machine.expand()
        #expect(machine.state == .expanded(tab: .home) && machine.panel == .timer)
        machine.collapse()
        machine.setActivities([])
        machine.expand()
        #expect(machine.panel == .calendar)
    }

    @Test func soundIsBundledAndNotSilent() throws {
        let url = try #require(Bundle.main.url(forResource: "TimerDone", withExtension: "caf"))
        let file = try AVAudioFile(forReading: url)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let samples = UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength))
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.5 && peak < 1)
    }
}
