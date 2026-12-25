import AppKit

/// One light tap on a Force Touch trackpad. Macs and mice without one stay silent.
@MainActor
enum Haptics {
    static func tap(_ settings: AppSettings) {
        guard settings.haptics else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    /// A pointer resting on the notch's edge must not make the trackpad buzz.
    nonisolated static func isNewVisit(now: Date, lastExit: Date) -> Bool { now.timeIntervalSince(lastExit) > 0.5 }
}
