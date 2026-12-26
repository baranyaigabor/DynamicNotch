import SwiftUI

enum NotchTab: String, CaseIterable, Equatable {
    case home, calendar, agents, reminders, shelf

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .calendar: "calendar"
        case .agents: AppSymbol.agent
        case .reminders: "checklist"
        case .shelf: "tray.full.fill"
        }
    }

    var title: String {
        switch self {
        case .home: "Home"
        case .calendar: "Calendar"
        case .agents: "Agents"
        case .reminders: "Reminders"
        case .shelf: "Shelf"
        }
    }

    /// Lists scroll up and down by themselves, so a vertical swipe must not close the notch.
    var scrolls: Bool { self == .calendar || self == .agents || self == .reminders }

    /// The tab a swipe leads to. Stays put at both ends.
    func neighbour(_ step: Int, in tabs: [NotchTab]) -> NotchTab {
        guard let index = tabs.firstIndex(of: self), tabs.indices.contains(index + step) else { return self }
        return tabs[index + step]
    }
}

enum HUDType: Equatable {
    case volume(level: Double, muted: Bool)
    case brightness(level: Double)
    case battery(percent: Int, charging: Bool, pluggedIn: Bool)
    case bluetooth(name: String, symbol: String, battery: Int?, connected: Bool)
    case agent(name: String, failed: Bool)
}

enum NotchState: Equatable {
    case idle
    case compact(primary: Activity)
    case split(primary: Activity, secondary: Activity)
    case expanded(tab: NotchTab)
    case hud(type: HUDType)
    case siriAura

    var isExpanded: Bool { if case .expanded = self { true } else { false } }

    /// What floats next to the surface. Screen sharing alone leaves the notch at rest.
    var detached: Activity? {
        switch self {
        case .split(_, let secondary): secondary
        case .compact(let activity) where activity.kind == .recording: activity
        default: nil
        }
    }
    /// The surface has exactly the shape of the camera housing.
    var isAtRest: Bool {
        switch self {
        case .idle, .siriAura: true
        case .compact(let activity): activity.kind == .recording
        default: false
        }
    }
}

/// One per display. Inputs go in, `resolve` picks the single visible state.
@MainActor @Observable
final class NotchStateMachine {
    private(set) var state: NotchState = .idle
    private(set) var showsAura = true
    /// Camera or microphone in use. Only a dot next to the notch, so it never pushes anything out.
    private(set) var privacy: Activity?
    var geometry: NotchGeometry
    var lastTab: NotchTab = .home
    /// Tabs that are turned on, in display order.
    var tabs = NotchTab.allCases { didSet { if let tab = expandedTab, !tabs.contains(tab) { expand(.home) } } }
    /// A panel in the Agents tab turns by sideways swipes itself, so they must not switch tabs.
    var ownsSwipes = false
    /// The shelf holds more files than fit, so sideways swipes on them must not switch tabs.
    var turnsFiles = false
    /// What the right half of Home shows. Every opening starts with the lyrics and activities, or with a ringing timer.
    var panel = HomePanel.main

    /// On its way out of sight or there already. Nothing opens or shows until it is back.
    private(set) var isTucked = false
    /// Above the edge of the display.
    private(set) var isAway = false

    @ObservationIgnored private(set) var expandedTab: NotchTab?
    @ObservationIgnored private var hud: HUDType?
    @ObservationIgnored private var activities: [Activity] = []
    @ObservationIgnored private var docked = false
    @ObservationIgnored private var hudTask: Task<Void, Never>?
    @ObservationIgnored private var slideTask: Task<Void, Never>?
    /// Called right before the animation, so the window can grow first.
    @ObservationIgnored var willTransition: ((NotchState) -> Void)?

    init(geometry: NotchGeometry) { self.geometry = geometry }

    nonisolated static func resolve(docked: Bool, expanded: NotchTab?, hud: HUDType?, activities: [Activity]) -> NotchState {
        if docked { return .siriAura }
        if let expanded { return .expanded(tab: expanded) }
        if let hud { return .hud(type: hud) }
        let sorted = activities.sorted { $0.priority > $1.priority }
        guard let first = sorted.first else { return .idle }
        return sorted.count > 1 ? .split(primary: first, secondary: sorted[1]) : .compact(primary: first)
    }

    static var animation: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            ? .easeOut(duration: 0.15)
            : .spring(response: 0.35, dampingFraction: 0.78)
    }

    static var closing: Animation { .spring(response: 0.22, dampingFraction: 1) }
    /// As long as Siri takes to fade its panel in and out.
    static let glow = Animation.easeOut(duration: 0.11)

    var size: CGSize { geometry.size(for: state) }

    /// The next opening shows the same tab again, unless it only opened for a file on its way in.
    func expand(_ tab: NotchTab? = nil, remembers: Bool = true) {
        guard !isTucked else { return }
        let rings = activities.contains(where: \.isRinging)
        if expandedTab == nil { panel = rings ? .timer : .main }
        let wanted = tab ?? (rings ? .home : lastTab)
        let target = tabs.contains(wanted) ? wanted : .home
        if remembers { lastTab = target }
        expandedTab = target
        hud = nil
        refresh()
    }

    func collapse() { expandedTab = nil; refresh() }

    /// Shrinks towards the resting notch while it already slides out over the edge. Comes back the other way round:
    /// down, and then open to what is going on.
    func tuck(_ tucked: Bool) {
        guard tucked != isTucked else { return }
        isTucked = tucked
        if tucked { expandedTab = nil; hud = nil }
        slideTask?.cancel()
        let isCalm = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard tucked else {
            withAnimation(isCalm ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.86)) { isAway = false }
            return refresh(delay: isCalm ? 0 : 0.14)
        }
        let isResting = state == .idle
        refresh()
        // In a step of its own: two animations started together would run as one.
        slideTask = Task { [weak self] in
            if !isResting, !isCalm { try? await Task.sleep(for: .milliseconds(40)) }
            guard !Task.isCancelled, let self else { return }
            withAnimation(isCalm ? .easeOut(duration: 0.15) : .easeIn(duration: 0.2)) { self.isAway = true }
        }
    }

    func setActivities(_ new: [Activity]) {
        // Already open while the timer ends: show it right there.
        if expandedTab == .home, new.contains(where: \.isRinging), !activities.contains(where: \.isRinging) { panel = .timer }
        activities = new.filter { !$0.kind.isPrivacyDot }
        let dot = new.first { $0.kind == .camera } ?? new.first { $0.kind == .microphone }
        if dot != privacy {
            withAnimation(.easeOut(duration: 0.2)) { privacy = dot }
            willTransition?(state)
        }
        refresh()
    }

    var canPresent: Bool { expandedTab == nil && !docked && !isTucked }

    /// Transient feedback: one shot, 1.5 s, restarted by the next event.
    func present(_ type: HUDType) {
        guard canPresent else { return }
        hud = type
        refresh()
        hudTask?.cancel()
        hudTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.hud = nil
            self?.refresh()
        }
    }

    func dock(aura: Bool) {
        docked = true
        expandedTab = nil
        hud = nil
        showsAura = aura
        refresh()
    }

    func undock() { guard docked else { return }; docked = false; refresh() }

    private func refresh(delay: Double = 0) {
        let next = isTucked ? .idle : Self.resolve(docked: docked, expanded: expandedTab, hud: hud, activities: activities)
        guard next != state else { return }
        willTransition?(next)
        // Leaving should feel immediate, so it is shorter and does not bounce.
        withAnimation((next == .idle || state.isExpanded ? Self.closing : Self.animation).delay(delay)) { state = next }
    }
}
