import AppKit
import SwiftUI

/// Owns the panel of one display and keeps the window as small as its state allows.
@MainActor
final class NotchWindowController {
    let displayID: CGDirectDisplayID
    let machine: NotchStateMachine
    private let panel = NotchPanel()
    private let container: NotchContainerView
    private let settings: AppSettings

    private var settleTask: Task<Void, Never>?
    private var hoverTask: Task<Void, Never>?
    private var pointerTask: Task<Void, Never>?
    private var isDragging = false
    private var lastExit = Date.distantPast
    private(set) var isHidden = false
    /// Mission Control is open.
    private var isSpread = false
    private var hideTask: Task<Void, Never>?
    private var scroll = CGSize.zero
    private var scrollHandled = false

    init(displayID: CGDirectDisplayID, geometry: NotchGeometry, services: AppServices) {
        self.displayID = displayID
        settings = services.settings
        machine = NotchStateMachine(geometry: geometry)
        container = NotchContainerView(hosting: NotchHostingView(rootView: AnyView(NotchRootView(machine: machine).environment(services))),
                                       canvas: geometry.canvasSize)
        panel.contentView = container
        machine.willTransition = { [weak self] in self?.prepareWindow(for: $0) }
        container.onHover = { [weak self] in self?.hoverChanged($0) }
        panel.onScroll = { [weak self] in self?.handleScroll($0) ?? false }
        panel.onEditingEnd = { [weak self] in self?.editingEnded() }
        machine.tabs = services.settings.tabs
        apply(windowSize(machine.state), for: machine.state)
        panel.orderFrontRegardless()
    }

    func update(geometry: NotchGeometry) {
        guard geometry != machine.geometry else { return }
        machine.geometry = geometry
        container.setCanvas(geometry.canvasSize)
        apply(windowSize(machine.state), for: machine.state)
    }

    func close() {
        settleTask?.cancel()
        hoverTask?.cancel()
        hideTask?.cancel()
        watchPointer(false)
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    /// Shows the panel when the app is opened again.
    func reveal() { machine.expand() }

    func setHidden(_ hidden: Bool) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        settle()
    }

    func setSpread(_ spread: Bool) {
        guard spread != isSpread else { return }
        isSpread = spread
        settle()
    }

    /// Slides away first and leaves the screen after that. Coming back it is there before it slides down.
    private func settle() {
        hideTask?.cancel()
        // Holding a file at the top edge opens Mission Control. The shelf it is meant for stays.
        let isAway = isHidden || isSpread && !isDragging
        // The pointer passes here on its way to the desktops at the top.
        panel.ignoresMouseEvents = isAway || machine.state == .siriAura
        if isAway { hoverTask?.cancel() }
        if !isHidden, !panel.isVisible { panel.orderFrontRegardless() }
        machine.tuck(isAway)
        guard isHidden else { return }
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled, let self, self.isHidden { self.panel.orderOut(nil) }
        }
    }

    // MARK: Window size

    private func windowSize(_ state: NotchState) -> CGSize {
        machine.geometry.windowSize(for: state, hasDot: machine.privacy != nil)
    }

    /// Grow to the union before animating, shrink to the final size once it settled.
    private func prepareWindow(for next: NotchState) {
        if !next.isExpanded, !isHidden { panel.releaseKeyboard() }
        watchPointer(next.isExpanded)
        let target = windowSize(next)
        let current = panel.frame.size
        apply(CGSize(width: max(target.width, current.width), height: max(target.height, current.height)), for: next)
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, let self else { return }
            self.apply(self.windowSize(self.machine.state), for: self.machine.state)
        }
    }

    private func apply(_ size: CGSize, for state: NotchState) {
        let geometry = machine.geometry
        panel.ignoresMouseEvents = state == .siriAura || isHidden || isSpread && !isDragging
        panel.setFrame(geometry.windowFrame(for: size), display: false)
        let surface = geometry.size(for: state)
        // Exactly the black shape: no canvas, no gap above an island, no flared corners.
        let flare = geometry.topRadius(for: state)
        container.hoverRect = CGRect(x: (size.width - surface.width) / 2, y: geometry.topGap,
                                   width: surface.width, height: surface.height).insetBy(dx: flare, dy: 0)
    }

    // MARK: Hover, click, swipe

    /// Changing desktops makes AppKit lose the exit event of the tracking area, and no pointer
    /// movement is delivered until the desktops stop sliding. So the position itself is checked,
    /// only while the notch is open.
    private func watchPointer(_ watches: Bool) {
        guard watches != (pointerTask != nil) else { return }
        pointerTask?.cancel()
        pointerTask = watches ? Task { [weak self] in
            while !Task.isCancelled {
                self?.container.syncHover()
                try? await Task.sleep(for: .milliseconds(50), tolerance: .milliseconds(10))
            }
        } : nil
    }

    private func hoverChanged(_ inside: Bool) {
        hoverTask?.cancel()
        if inside, !machine.state.isExpanded, NSEvent.pressedMouseButtons == 0, Haptics.isNewVisit(now: .now, lastExit: lastExit) {
            Haptics.tap(settings)
        }
        if !inside { lastExit = .now }
        if inside {
            // A pressed button means the pointer is dragging something past the notch.
            guard settings.opensOnHover, !machine.state.isExpanded, NSEvent.pressedMouseButtons == 0 else { return }
            schedule(after: settings.hoverDelay) {
                $0.container.syncHover()
                if $0.container.isInside { $0.machine.expand() }
            }
        } else if machine.state.isExpanded, !isDragging {
            schedule(after: 0.05) {
                $0.container.syncHover()
                if !$0.container.isInside, !$0.panel.isEditing { $0.machine.collapse() }
            }
        }
    }

    /// The pointer may leave while the user types. The notch closes once the typing is over.
    private func editingEnded() {
        guard machine.state.isExpanded, !isDragging else { return }
        schedule(after: 0.05) {
            $0.container.syncHover()
            if !$0.container.isInside { $0.machine.collapse() }
        }
    }

    private func schedule(after seconds: Double, _ action: @escaping @MainActor (NotchWindowController) -> Void) {
        hoverTask?.cancel()
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            action(self)
        }
    }

    /// The notch and a hand's breadth around it, once the pointer comes close to that.
    func dropArea(near point: CGPoint) -> CGRect? {
        guard !isHidden, !isSpread else { return nil }
        let area = machine.geometry.dropArea(around: machine.size)
        return area.insetBy(dx: -250, dy: -250).contains(point) ? area : nil
    }

    /// Keeps the shelf open while files are being dragged in or out.
    func dragBegan(opensShelf: Bool) {
        hoverTask?.cancel()
        isDragging = true
        if opensShelf { machine.expand(.shelf, remembers: false) }
    }

    func dragEnded() {
        guard isDragging else { return }
        isDragging = false
        if isSpread { return settle() }
        schedule(after: 0.3) {
            $0.container.syncHover()
            if !$0.container.isInside { $0.machine.collapse() }
        }
    }

    private func handleScroll(_ event: NSEvent) -> Bool {
        guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else {
            // What is left of the swipe that led to the shelf must not turn its files as well.
            return scrollHandled && machine.state == .expanded(tab: .shelf)
        }
        if event.phase.contains(.began) { scroll = .zero; scrollHandled = false }
        // A list that saw the fingers land has to see them leave, or it waits for more for ever.
        if !event.phase.isDisjoint(with: [.ended, .cancelled]) { return false }
        guard !scrollHandled else { return true }
        // Normalised so positive means the fingers moved right / down.
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        scroll.width += event.scrollingDeltaX * sign
        scroll.height += event.scrollingDeltaY * sign
        let horizontal = abs(scroll.width) > abs(scroll.height) * 1.5

        guard case .expanded(let tab) = machine.state else {
            if scroll.height > 24 { scrollHandled = true; Haptics.tap(settings); machine.expand() }
            return true
        }
        // The right half of Home scrolls up and down by itself: lyrics, outputs and the timer's wheels.
        if tab == .home, !horizontal, event.locationInWindow.x > panel.frame.width / 2 { return false }
        // The strip of days turns sideways. Below it a swipe switches tabs as everywhere else.
        if tab == .calendar, panel.frame.height - event.locationInWindow.y < machine.geometry.topGap + machine.geometry.headerHeight + CalendarTabView.stripHeight { return false }
        if tab == .agents, machine.ownsSwipes { return false }
        // The files turn sideways, and a swipe up on them still closes the notch.
        if tab == .shelf, machine.turnsFiles, horizontal || scroll.height > -40,
           ShelfZone.isOverFiles(panel.convertPoint(toScreen: event.locationInWindow), in: machine.geometry.surfaceFrame(for: machine.state)) { return false }
        if horizontal, abs(scroll.width) > 40 {
            scrollHandled = true
            let target = tab.neighbour(scroll.width < 0 ? 1 : -1, in: machine.tabs)
            if target != tab { Haptics.tap(settings); machine.expand(target) }
            return true
        }
        if tab.scrolls, !horizontal { return false }
        if !horizontal, scroll.height < -40 {
            scrollHandled = true
            Haptics.tap(settings)
            machine.collapse()
            return true
        }
        return horizontal
    }
}
