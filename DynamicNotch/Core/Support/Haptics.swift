import AppKit

/// One light tap on a Force Touch trackpad. Macs and mice without one stay silent.
@MainActor
enum Haptics {
    private static var last = Date.distantPast

    static func tap(_ settings: AppSettings) {
        // A fast scroll would otherwise blur single taps into a buzz.
        guard settings.haptics, Date.now.timeIntervalSince(last) > 0.03 else { return }
        last = .now
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: Wheels

    private static let trackpads = TrackpadActuator()
    private static var trackpadCount = 0
    /// One panel can still be closing while another display opens its own.
    private static var openPanels = 0
    #if DEBUG
    private(set) static var detents = 0
    #endif

    /// Opening takes a moment, so it happens with the panel and not at the first number.
    /// Every time anew, because a Magic Trackpad can come and go.
    static func prepareWheels() {
        openPanels += 1
        guard openPanels == 1 else { return }
        Task {
            await trackpads.close()
            let count = await trackpads.open()
            trackpadCount = openPanels > 0 ? count : 0
        }
    }

    static func releaseWheels() {
        openPanels -= 1
        guard openPanels == 0 else { return }
        trackpadCount = 0
        Task { await trackpads.close() }
    }

    /// One notch of a wheel: firm enough to feel under moving fingers.
    static func detent(_ settings: AppSettings) {
        guard trackpadCount > 0 else { return tap(settings) }
        guard settings.haptics, Date.now.timeIntervalSince(last) > 0.03 else { return }
        last = .now
        Task {
            let accepted = await trackpads.pulse(.detent)
            #if DEBUG
            if accepted { detents += 1 }
            #endif
        }
    }

    /// A pointer resting on the notch's edge must not make the trackpad buzz.
    nonisolated static func isNewVisit(now: Date, lastExit: Date) -> Bool { now.timeIntervalSince(lastExit) > 0.5 }
}
