import AVFoundation

/// Rings like the Apple Watch: a short buzz that leads into one bell, about every three seconds.
@MainActor
final class TimerAlarm {
    private static let period = Duration.milliseconds(3070), step = Duration.milliseconds(90), pulses = 6
    /// Nobody may be there to stop it.
    private static let rings = 20

    private let settings: AppSettings
    private var task: Task<Void, Never>?
    private var player: AVAudioPlayer?

    var isPlaying: Bool { player?.isPlaying ?? false }

    init(settings: AppSettings) { self.settings = settings }

    func start() {
        stop()
        player = Bundle.main.url(forResource: "TimerDone", withExtension: "caf").flatMap { try? AVAudioPlayer(contentsOf: $0) }
        player?.prepareToPlay()
        task = Task { [weak self, haptics = settings.haptics] in
            let trackpads = haptics ? TrackpadActuator() : nil, clock = ContinuousClock()
            await trackpads?.open()
            if Task.isCancelled { return }
            var start = clock.now
            for _ in 0..<Self.rings {
                for pulse in 0..<Self.pulses {
                    await trackpads?.pulse(.alarm)
                    try? await clock.sleep(until: start + Self.step * (pulse + 1))
                    if Task.isCancelled { return }
                }
                self?.player?.currentTime = 0
                self?.player?.play()
                await trackpads?.pulse(.alarm)
                start += Self.period
                try? await clock.sleep(until: start)
                if Task.isCancelled { return }
            }
            self?.player = nil
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
    }
}
