/// Sleeps on a clock that stands still while the Mac sleeps, so that a call interrupted by a
/// closed lid gets its full grace after waking.
@MainActor
final class MicScheduler: MicScheduling {
    private let clock = SuspendingClock()
    private let origin = SuspendingClock().now
    private var task: Task<Void, Never>?

    var now: Duration { origin.duration(to: clock.now) }

    func schedule(after delay: Duration, _ action: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task { [clock] in
            try? await Task.sleep(for: delay, clock: clock)
            if !Task.isCancelled { action() }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}
