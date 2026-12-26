import CoreGraphics
import Foundation
import Testing
@testable import DynamicNotch

struct StateTests {
    private let media = Activity(kind: .media), timer = Activity(kind: .timer), recording = Activity(kind: .recording)
    private let hud = HUDType.volume(level: 0.5, muted: false)

    @Test func nothingToShowIsIdle() {
        #expect(NotchStateMachine.resolve(docked: false, expanded: nil, hud: nil, activities: []) == .idle)
    }

    @Test func activitiesAreSortedByPriority() {
        #expect(NotchStateMachine.resolve(docked: false, expanded: nil, hud: nil, activities: [media]) == .compact(primary: media))
        #expect(NotchStateMachine.resolve(docked: false, expanded: nil, hud: nil, activities: [media, timer, recording])
            == .split(primary: timer, secondary: media))
        #expect(NotchStateMachine.resolve(docked: false, expanded: nil, hud: nil, activities: [recording, media]) == .split(primary: media, secondary: recording))
    }

    @Test func strongerInputsWin() {
        #expect(NotchStateMachine.resolve(docked: false, expanded: nil, hud: hud, activities: [media]) == .hud(type: hud))
        #expect(NotchStateMachine.resolve(docked: false, expanded: .shelf, hud: hud, activities: [media]) == .expanded(tab: .shelf))
        #expect(NotchStateMachine.resolve(docked: true, expanded: .shelf, hud: hud, activities: [media]) == .siriAura)
    }

    @Test(arguments: [notch, island]) func siriAndScreenSharingKeepTheRestingShape(geometry: NotchGeometry) {
        for state in [NotchState.siriAura, .compact(primary: recording)] {
            #expect(geometry.size(for: state) == geometry.restingSize)
            #expect(geometry.bottomRadius(for: state) == geometry.bottomRadius(for: .idle) && geometry.topRadius(for: state) == 0)
        }
        #expect(NotchState.compact(primary: recording).detached == recording)
        #expect(NotchState.compact(primary: media).detached == nil)
        // The pill next to the notch has to fit into the window.
        let room = geometry.windowSize(for: .compact(primary: recording)).width - geometry.restingSize.width
        #expect(room / 2 >= NotchGeometry.bubbleGap + ScreenSharingPill.size.width)
    }

    @MainActor @Test func cameraAndMicrophoneAreOnlyADot() {
        let machine = NotchStateMachine(geometry: Self.notch), microphone = Activity(kind: .microphone), camera = Activity(kind: .camera)
        machine.setActivities([microphone])
        #expect(machine.state == .idle && machine.privacy == microphone)
        machine.setActivities([microphone, camera, media, timer])
        #expect(machine.state == .split(primary: timer, secondary: media) && machine.privacy == camera)
        machine.setActivities([media])
        #expect(machine.state == .compact(primary: media) && machine.privacy == nil)
        for state in [NotchState.idle, .compact(primary: media), .split(primary: timer, secondary: recording)] {
            let bubble = state.detached.map { NotchGeometry.bubbleGap + Self.notch.bubbleWidth(for: $0) } ?? 0
            let room = (Self.notch.windowSize(for: state, hasDot: true).width - Self.notch.size(for: state).width) / 2
            #expect(room >= bubble + NotchGeometry.bubbleGap + NotchGeometry.dotSize)
        }
    }

    @Test func barReachesBelowTheCameraHousing() {
        let geometry = NotchGeometry(mode: .notch, screenFrame: CGRect(x: 0, y: 0, width: 1728, height: 1117), restingSize: CGSize(width: 185, height: 32))
        #expect(geometry.size(for: .compact(primary: Activity(kind: .media))).height == 33)
        #expect(geometry.size(for: .idle).height == 32)
    }

    @MainActor @Test func windowGrowsBeforeTheStateChanges() {
        let machine = NotchStateMachine(geometry: Self.notch)
        var seen: [(NotchState, NotchState)] = []
        machine.willTransition = { [unowned machine] in seen.append((machine.state, $0)) }
        machine.expand(.home)
        machine.expand(.home)
        #expect(seen.count == 1)
        #expect(seen.first?.0 == .idle && seen.first?.1 == .expanded(tab: .home))
        machine.collapse()
        #expect(machine.state == .idle)
    }

    @Test func swipesGoThroughTheEnabledTabs() {
        let all = NotchTab.allCases, few: [NotchTab] = [.home, .shelf]
        #expect(NotchTab.home.neighbour(1, in: all) == .calendar)
        #expect(NotchTab.home.neighbour(1, in: few) == .shelf)
        #expect(NotchTab.home.neighbour(-1, in: all) == .home)
        #expect(NotchTab.shelf.neighbour(1, in: all) == .shelf)
    }

    @MainActor @Test func aTuckedNotchShowsNothingAndComesBackToWhatGoesOn() {
        let machine = NotchStateMachine(geometry: Self.notch)
        machine.setActivities([media])
        machine.expand(.home)
        machine.tuck(true)
        #expect(machine.state == .idle && machine.isTucked && !machine.canPresent)
        machine.expand()
        machine.present(hud)
        machine.setActivities([media, timer])
        #expect(machine.state == .idle)
        machine.tuck(false)
        #expect(machine.state == .split(primary: timer, secondary: media))
    }

    @MainActor @Test func aFileOnItsWayInDoesNotDecideTheNextOpening() {
        let machine = NotchStateMachine(geometry: Self.notch)
        machine.expand(.shelf, remembers: false)
        #expect(machine.state == .expanded(tab: .shelf))
        machine.collapse()
        machine.expand()
        #expect(machine.state == .expanded(tab: .home))
    }

    @MainActor @Test func turningATabOffLeavesIt() {
        let machine = NotchStateMachine(geometry: Self.notch)
        machine.expand(.reminders)
        machine.tabs = [.home, .shelf]
        #expect(machine.state == .expanded(tab: .home))
        machine.expand(.agents)
        #expect(machine.state == .expanded(tab: .home))
    }

    @MainActor @Test func mutedReplacesTheMicrophoneAndComesFirst() {
        let manager = LiveActivityManager()
        for kind in [Activity.Kind.microphone, .timer, .muted] { manager.set(Activity(kind: kind), for: kind) }
        #expect(manager.activities.max { $0.priority < $1.priority }?.kind == .muted)
        #expect(!manager.activities.contains { $0.kind == .microphone })
    }

    @MainActor @Test func cameraHidesTheMicrophoneActivity() {
        let manager = LiveActivityManager()
        manager.set(Activity(kind: .microphone), for: .microphone)
        manager.set(Activity(kind: .camera), for: .camera)
        #expect(manager.activities.map(\.kind) == [.camera])
        manager.set(nil, for: .camera)
        #expect(manager.activities.map(\.kind) == [.microphone])
    }

    static let screen = CGRect(x: 100, y: 50, width: 1512, height: 982)
    static let notch = NotchGeometry(mode: .notch, screenFrame: screen, restingSize: CGSize(width: 190, height: 32))
    static let island = NotchGeometry(mode: .island, screenFrame: screen, restingSize: CGSize(width: 120, height: 28))

    @Test(arguments: [notch, island]) func windowsArePinnedToTheTopCentre(geometry: NotchGeometry) {
        for state in [NotchState.idle, .compact(primary: media), .expanded(tab: .home), .hud(type: hud), .siriAura] {
            let frame = geometry.windowFrame(for: geometry.windowSize(for: state))
            #expect(frame.maxY == Self.screen.maxY)
            #expect(abs(frame.midX - Self.screen.midX) <= 1)
        }
    }

    @Test func restingNotchCoversExactlyTheCameraHousing() {
        #expect(Self.notch.windowSize(for: .idle) == CGSize(width: 190, height: 32))
    }

    @Test func shapesStayInsideTheirRect() {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 40)
        #expect(rect.insetBy(dx: -0.01, dy: -0.01).contains(NotchShape(topRadius: 6, bottomRadius: 13).path(in: rect).boundingRect))
        #expect(NotchShape(topRadius: 50, bottomRadius: 500).path(in: rect).boundingRect.maxY <= 40.01)
    }

    @Test func fullscreenDetection() {
        let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(FullscreenMonitor.covers(display, display: display, notch: 32))
        #expect(FullscreenMonitor.covers(CGRect(x: 0, y: 32, width: 1512, height: 950), display: display, notch: 32))
        #expect(!FullscreenMonitor.covers(CGRect(x: 0, y: 32, width: 1512, height: 950), display: display, notch: 0))
        #expect(!FullscreenMonitor.covers(CGRect(x: 0, y: 32, width: 1512, height: 850), display: display, notch: 32))
    }

    @Test func dockedPanelSitsCentredBelowTheSurface() {
        let origin = CampoDockingService.dockedOrigin(panel: CGSize(width: 520, height: 137), display: CGRect(x: 2560, y: -263, width: 1080, height: 1920), surfaceBottom: 48)
        #expect(origin == CGPoint(x: 2840, y: -207))
    }

    @Test func hapticsNeedANewVisit() {
        let exit = Date(timeIntervalSince1970: 100)
        #expect(!Haptics.isNewVisit(now: exit + 0.2, lastExit: exit))
        #expect(Haptics.isNewVisit(now: exit + 0.6, lastExit: exit))
        #expect(Haptics.isNewVisit(now: .now, lastExit: .distantPast))
    }

    /// Opacities as Siri's window reported them.
    private func fades(_ opacities: [Double]) -> [Bool] {
        var fade = PanelFade()
        return opacities.map { fade.add($0); return fade.isFading }
    }

    @Test func openingPanelIsNeverFading() {
        // Rises at once, then dips a little while the content settles.
        #expect(!fades([0, 0.16, 0.34, 0.62, 0.78, 0.96, 1, 0.99, 0.9899, 0.995, 1]).contains(true))
    }

    @Test func closingPanelFadesFromTheFirstFrames() {
        // It flickers up to one percent at the very end, which is no new opening.
        #expect(fades([1, 0.94, 0.75, 0.38, 0.04, 0, 0.004, 0.0101, 0]) == [false] + Array(repeating: true, count: 8))
    }

    @Test func resizingPanelKeepsTheGlow() {
        #expect(!fades([1, 1, 1, 1]).contains(true))
    }

    @Test func panelCanReopenWhileItFades() {
        #expect(fades([1, 0.7, 0.3, 0.45, 0.8]) == [false, true, true, false, false])
        // Dismissed before it was fully there.
        #expect(fades([0.2, 0.6, 0.4]) == [false, false, true])
    }

    @Test func slideStartsFastAndEndsExactly() {
        let start = CGPoint(x: 604, y: 200), target = CGPoint(x: 604, y: 40)
        let path = (0...10).map { CampoDockingService.slidePoint(from: start, to: target, progress: Double($0) / 10).y }
        #expect(path.first == 200 && path.last == 40)
        #expect(path == path.sorted(by: >))
        #expect(path[0] - path[1] > path[8] - path[9])
    }
}
