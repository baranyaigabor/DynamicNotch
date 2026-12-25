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

    /// A pointer resting on the notch's edge must not make the trackpad buzz.
    nonisolated static func isNewVisit(now: Date, lastExit: Date) -> Bool { now.timeIntervalSince(lastExit) > 0.5 }
}
