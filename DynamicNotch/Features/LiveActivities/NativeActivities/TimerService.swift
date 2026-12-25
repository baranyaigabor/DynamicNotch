import AppKit

/// Countdown with a single wake-up at its end. The visible text ticks by itself.
@MainActor @Observable
final class TimerService {
    private(set) var startedAt: Date?
    private(set) var endsAt: Date?
    private(set) var remainingWhenPaused: TimeInterval?
    @ObservationIgnored var onChange: ((Activity?) -> Void)?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isActive: Bool { endsAt != nil || remainingWhenPaused != nil }

    func start(minutes: Double) { run(seconds: minutes * 60) }

    func pause() {
        guard let endsAt else { return }
        task?.cancel()
        remainingWhenPaused = max(0, endsAt.timeIntervalSinceNow)
        self.endsAt = nil
        publish()
    }

    func resume() { if let remainingWhenPaused { run(seconds: remainingWhenPaused) } }

    func cancel() {
        task?.cancel()
        startedAt = nil
        endsAt = nil
        remainingWhenPaused = nil
        publish()
    }

    private func run(seconds: TimeInterval) {
        task?.cancel()
        remainingWhenPaused = nil
        startedAt = .now
        endsAt = Date(timeIntervalSinceNow: seconds)
        publish()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            NSSound(named: "Glass")?.play()
            self?.cancel()
        }
    }

    private func publish() {
        guard isActive else { onChange?(nil); return }
        let paused = remainingWhenPaused.map { SeekBar.format($0) }
        onChange?(Activity(kind: .timer, title: paused ?? "Timer", startedAt: startedAt, endsAt: endsAt, isPaused: paused != nil))
    }
}
