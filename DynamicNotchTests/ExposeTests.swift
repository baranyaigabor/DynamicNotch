import AppKit
import Testing
@testable import DynamicNotch

/// The hints that come before the window of Mission Control does.
@MainActor
@Suite struct ExposeTests {
    private final class Log { var changes: [Bool] = [] }

    private func monitor() -> (ExposeMonitor, Log) {
        let monitor = ExposeMonitor(), log = Log()
        monitor.startByHand()
        monitor.onChange = { log.changes.append($0) }
        return (monitor, log)
    }
    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    /// Open long enough that closing counts.
    private func opened() async -> (ExposeMonitor, Log) {
        let (monitor, log) = monitor()
        monitor.cover(1, isThere: true)
        await wait(350)
        return (monitor, log)
    }

    @Test func swipeOpensBeforeTheWindowIsThere() {
        let (monitor, log) = monitor()
        monitor.swiped(.began)
        #expect(log.changes.isEmpty)   // A swipe alone may lead nowhere.
        monitor.rearranges()
        #expect(log.changes == [true])
        monitor.cover(1, isThere: true)
        monitor.rearranges()
        monitor.swiped(.ended)
        #expect(log.changes == [true])
    }

    @Test func swipeClosesBeforeTheWindowIsGone() async {
        let (monitor, log) = await opened()
        monitor.swiped(.began)
        monitor.rearranges()
        monitor.swiped(.ended)
        #expect(log.changes == [true, false])
        monitor.cover(1, isThere: false)
        await wait(100)
        #expect(log.changes == [true, false])
    }

    @Test func hintsMayComeInEitherOrder() async {
        let (monitor, log) = await opened()
        monitor.rearranges()
        monitor.swiped(.began)
        #expect(log.changes == [true, false])
    }

    @Test func takenBackSwipeLeavesItOpen() async {
        let (monitor, log) = await opened()
        monitor.swiped(.began)
        monitor.rearranges()
        monitor.swiped(.cancelled)
        await wait(1100)
        #expect(log.changes == [true, false, true])
    }

    @Test func openingThatNeverHappensEnds() async {
        let (monitor, log) = monitor()
        monitor.swiped(.began)
        monitor.rearranges()
        monitor.swiped(.cancelled)
        await wait(1100)
        #expect(log.changes == [true, false])
    }

    @Test func keyClosesEarlyButAnotherDesktopDoesNot() async {
        let (monitor, log) = await opened()
        monitor.rearranges()
        monitor.spaceChanged()
        await wait(60)
        #expect(log.changes == [true])
        await wait(100)
        monitor.rearranges()
        await wait(60)
        #expect(log.changes == [true, false])
    }

    @Test func changingDesktopsAloneDoesNothing() async {
        let (monitor, log) = monitor()
        monitor.rearranges()
        await wait(60)
        #expect(log.changes.isEmpty)
    }

    /// The notch must not flash over a full screen.
    @Test func waitsForTheWindowWhereAFullScreenMayFollow() async {
        let (monitor, log) = await opened()
        monitor.mayMeetFullscreen = true
        monitor.rearranges()
        await wait(60)
        #expect(log.changes == [true])
        monitor.spaceChanged()
        monitor.swiped(.began)
        monitor.rearranges()
        #expect(log.changes == [true])
        monitor.cover(1, isThere: false)
        await wait(100)
        #expect(log.changes == [true, false])
    }

    @Test func opensAgainWhileItStillCloses() async {
        let (monitor, log) = await opened()
        monitor.swiped(.began); monitor.rearranges(); monitor.swiped(.ended)
        monitor.swiped(.began); monitor.rearranges(); monitor.swiped(.ended)
        monitor.cover(1, isThere: false)
        await wait(100)
        monitor.cover(2, isThere: true)
        #expect(log.changes == [true, false, true])
    }

    @Test func filesAreCaughtAroundTheNotch() {
        let geometry = NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117), restingSize: CGSize(width: 185, height: 37))
        let area = geometry.dropArea(around: CGSize(width: 270, height: 38))
        // Where the hand stopped in front of the notch, and the very edge.
        #expect(area.contains(CGPoint(x: 930, y: 1117 - 70)))
        #expect(area.contains(CGPoint(x: 920, y: 1116.5)))
        #expect(!area.contains(CGPoint(x: 930, y: 1117 - 150)))
        #expect(!area.contains(CGPoint(x: 500, y: 1100)))
    }

    @Test func popupsOpenOnTheClickedDisplay() {
        // Upright, to the left of the main display and reaching below it.
        let screen = CGRect(x: -1080, y: -244, width: 1080, height: 1920), visible = CGRect(x: -1080, y: -244, width: 1080, height: 1890)
        #expect(PopupScreen.origin(for: CGRect(x: 1000, y: 500, width: 560, height: 440), on: screen, visible: visible) == CGPoint(x: -820, y: 481))
        // Moved by the user, but on that display.
        #expect(PopupScreen.origin(for: CGRect(x: -900, y: 100, width: 560, height: 440), on: screen, visible: visible) == nil)
        // Too tall: the title bar has to stay in reach.
        #expect(PopupScreen.origin(for: CGRect(x: 1000, y: 0, width: 560, height: 2000), on: screen, visible: visible) == CGPoint(x: -820, y: -354))
    }

    @Test func droppingLeftSendsAndDroppingRightKeeps() {
        let surface = CGRect(x: 500, y: 900, width: 680, height: 217)
        #expect(ShelfZone(at: CGPoint(x: 560, y: 960), in: surface) == .airDrop)
        #expect(ShelfZone(at: CGPoint(x: 900, y: 960), in: surface) == .shelf)
        #expect(ShelfZone(at: CGPoint(x: 560, y: 1110), in: surface) == .shelf)
    }

    @Test func filesTurnOnlyWhereTheyAre() {
        let surface = CGRect(x: 500, y: 900, width: 680, height: 217)
        #expect(ShelfZone.isOverFiles(CGPoint(x: 900, y: 1000), in: surface))
        // AirDrop, the buttons below the files and the tabs above them.
        #expect(!ShelfZone.isOverFiles(CGPoint(x: 560, y: 1000), in: surface))
        #expect(!ShelfZone.isOverFiles(CGPoint(x: 900, y: 930), in: surface))
        #expect(!ShelfZone.isOverFiles(CGPoint(x: 900, y: 1100), in: surface))
    }
}
