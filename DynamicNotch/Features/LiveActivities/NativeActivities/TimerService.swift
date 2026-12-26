import Foundation

/// Countdown with a single wake-up at its end. The visible text ticks by itself.
/// Like on the Apple Watch, a finished timer rings until it is stopped or repeated.
@MainActor @Observable
final class TimerService {
    private(set) var startedAt: Date?
    private(set) var endsAt: Date?
    private(set) var remainingWhenPaused: TimeInterval?
    private(set) var isFinished = false
    /// The full length, for Repeat. Pausing does not change it.
    private(set) var duration: TimeInterval = 0
    @ObservationIgnored var onChange: ((Activity?) -> Void)?
    @ObservationIgnored var onRing: ((Bool) -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isActive: Bool { endsAt != nil || remainingWhenPaused != nil || isFinished }

    func start(seconds: TimeInterval) {
        guard seconds > 0 else { return }
        duration = seconds
        run(seconds: seconds)
    }

    func restart() { start(seconds: duration) }

    func pause() {
        guard let endsAt else { return }
        task?.cancel()
        remainingWhenPaused = max(0, endsAt.timeIntervalSinceNow)
        self.endsAt = nil
        publish()
    }

    func resume() { if let remainingWhenPaused { run(seconds: remainingWhenPaused) } }

    func cancel() {
        reset()
        publish()
    }

    private func run(seconds: TimeInterval) {
        reset()
        startedAt = .now
        endsAt = Date(timeIntervalSinceNow: seconds)
        publish()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finish()
        }
    }

    private func finish() {
        reset()
        isFinished = true
        publish()
        onRing?(true)
    }

    private func reset() {
        task?.cancel()
        startedAt = nil
        endsAt = nil
        remainingWhenPaused = nil
        if isFinished { isFinished = false; onRing?(false) }
    }

    private func publish() {
        guard isActive else { onChange?(nil); return }
        let paused = remainingWhenPaused.map { SeekBar.format($0) }
        onChange?(Activity(kind: .timer, title: paused ?? "Timer", startedAt: startedAt, endsAt: endsAt, isPaused: paused != nil, isRinging: isFinished))
    }
}
