import AppKit

/// Per-display layout. Pure values, so every size is testable without a window.
struct NotchGeometry: Equatable {
    enum Mode: Equatable { case notch, island }

    let mode: Mode
    /// AppKit coordinates (origin bottom-left of the primary display).
    let screenFrame: CGRect
    /// Physical notch, or the resting capsule on displays without one.
    let restingSize: CGSize

    static let islandTopGap: CGFloat = 8
    static let bubbleGap: CGFloat = 8
    static let contentHeight: CGFloat = 172
    static let dotSize: CGFloat = 6
    /// What the dot needs beside the surface.
    static let dotRoom: CGFloat = bubbleGap + dotSize + 2

    init(mode: Mode, screenFrame: CGRect, restingSize: CGSize) {
        self.mode = mode
        self.screenFrame = screenFrame
        self.restingSize = restingSize
    }

    @MainActor
    init(screen: NSScreen, externalStyle: ExternalStyle) {
        let inset = screen.safeAreaInsets.top
        if inset > 0 {
            // Built-in notch: draw the measured size and keep it for displays that cannot be measured.
            let measured = NotchModel.measure(screen)
            if let measured {
                NotchModel.remember(measured, model: NotchModel.currentModel, defaults: .standard)
            }
            let size = measured?.size ?? CGSize(width: 200, height: inset)
            self.init(mode: .notch, screenFrame: screen.frame, restingSize: size)
        } else if externalStyle == .notch {
            // External display drawn as a notch: attached built-in measurement, then saved, table, default.
            let size = NotchModel.resolve(attached: NotchModel.attachedNotch(), model: NotchModel.currentModel, defaults: .standard)
            self.init(mode: .notch, screenFrame: screen.frame, restingSize: size)
        } else {
            self.init(mode: .island, screenFrame: screen.frame, restingSize: CGSize(width: 120, height: 28))
        }
    }

    /// The black shape on the display.
    func surfaceFrame(for state: NotchState) -> CGRect {
        let size = size(for: state)
        return CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - topGap - size.height, width: size.width, height: topGap + size.height)
    }

    /// Where a file is meant for the notch: a hand's breadth around the surface, up to the edge of the display.
    func dropArea(around surface: CGSize) -> CGRect {
        let size = CGSize(width: max(surface.width, restingSize.width) + 180, height: topGap + max(surface.height, restingSize.height) + 60)
        return CGRect(x: screenFrame.midX - size.width / 2, y: screenFrame.maxY - size.height, width: size.width, height: size.height)
    }

    var topGap: CGFloat { mode == .island ? Self.islandTopGap : 0 }
    var headerHeight: CGFloat { max(restingSize.height, 32) }
    /// One point more than the camera housing, which would otherwise cover half of the bottom rim.
    var barHeight: CGFloat { mode == .notch ? restingSize.height + 1 : 34 }
    /// Space the content has to leave free for the camera housing.
    var cameraWidth: CGFloat { mode == .notch ? restingSize.width : 44 }
    var bubbleSize: CGFloat { barHeight }
    /// Screen sharing keeps the wide shape it has in the menu bar.
    func bubbleWidth(for activity: Activity) -> CGFloat { activity.kind == .recording ? ScreenSharingPill.size.width : bubbleSize }

    func size(for state: NotchState) -> CGSize {
        if state.isAtRest { return restingSize }
        let flare = 2 * topRadius(for: state)
        switch state {
        case .idle, .siriAura:
            return restingSize
        case .compact(let activity), .split(let activity, _):
            return CGSize(width: cameraWidth + 2 * Self.wing(for: activity) + flare, height: barHeight)
        case .hud:
            return CGSize(width: cameraWidth + 2 * 120 + flare, height: barHeight)
        case .expanded:
            return CGSize(width: min(680, screenFrame.width - 40), height: headerHeight + Self.contentHeight)
        }
    }

    /// Both wings share one width so the content stays centred on the camera.
    static func wing(for activity: Activity) -> CGFloat {
        switch activity.kind {
        case .media: 44
        case .meeting: 112
        case .bridged, .muted: 90
        default: 62
        }
    }

    func topRadius(for state: NotchState) -> CGFloat {
        guard mode == .notch, !state.isAtRest else { return 0 }
        switch state {
        case .expanded: return 14
        default: return 6
        }
    }

    func bottomRadius(for state: NotchState) -> CGFloat {
        if state.isAtRest { return mode == .notch ? 10 : restingSize.height / 2 }
        return switch (mode, state) {
        case (.island, .expanded): 30
        case (.island, _): barHeight / 2
        case (.notch, .expanded): 26
        case (.notch, _): 13
        }
    }

    /// Room around the surface for the spring's overshoot, the bubble and the glow.
    func canvasPadding(for state: NotchState) -> CGSize {
        if let detached = state.detached { return CGSize(width: Self.bubbleGap + bubbleWidth(for: detached) + Self.dotRoom, height: 8) }
        return switch state {
        case .idle: CGSize(width: 0, height: 0)
        case .compact, .split, .hud: CGSize(width: Self.dotRoom, height: 8)
        case .expanded, .siriAura: CGSize(width: 24, height: 24)
        }
    }

    func windowSize(for state: NotchState, hasDot: Bool = false) -> CGSize {
        let size = size(for: state)
        var pad = canvasPadding(for: state)
        if hasDot { pad.width = max(pad.width, Self.dotRoom) }
        return CGSize(width: size.width + 2 * pad.width, height: size.height + topGap + pad.height)
    }

    /// Large enough for every state.
    var canvasSize: CGSize {
        CGSize(width: screenFrame.width, height: windowSize(for: .expanded(tab: .home)).height)
    }

    /// Every window is centred on the display and pinned to its top edge.
    func windowFrame(for size: CGSize) -> CGRect {
        CGRect(x: (screenFrame.midX - size.width / 2).rounded(), y: screenFrame.maxY - size.height,
               width: size.width.rounded(), height: size.height)
    }
}
