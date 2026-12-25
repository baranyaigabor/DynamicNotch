#if DEBUG
import AppKit

/// Opens and closes the island repeatedly and reports late main-thread frames.
@MainActor
final class FrameProbe: NSObject {
    private var last: CFTimeInterval = 0
    private var intervals: [Double] = []
    private var refresh = 0.0

    static func run(_ machines: [NotchStateMachine]) async {
        guard let screen = NSScreen.main else { return }
        let probe = FrameProbe()
        let link = screen.displayLink(target: probe, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 240, preferred: Float(screen.maximumFramesPerSecond))
        link.add(to: .main, forMode: .common)
        try? await Task.sleep(for: .seconds(1))
        probe.intervals = []
        for index in 0..<20 {
            machines.forEach { index.isMultiple(of: 2) ? $0.expand(index % 4 == 0 ? .home : .shelf) : $0.collapse() }
            try? await Task.sleep(for: .milliseconds(900))
        }
        link.invalidate()
        let sorted = probe.intervals.sorted()
        guard !sorted.isEmpty else { return }
        let late = sorted.filter { $0 > probe.refresh * 1.5 }.count
        let report = String(format: "frames %d, refresh %.2f ms, median %.2f ms, p99 %.2f ms, max %.2f ms, late %.2f%%\n", sorted.count, probe.refresh * 1000,
                            sorted[sorted.count / 2] * 1000, sorted[sorted.count * 99 / 100] * 1000, sorted[sorted.count - 1] * 1000, 100 * Double(late) / Double(sorted.count))
        try? report.write(toFile: "/tmp/dynamicnotch-frames.txt", atomically: true, encoding: .utf8)
    }

    @objc private func tick(_ link: CADisplayLink) {
        refresh = link.duration
        if last > 0 { intervals.append(link.timestamp - last) }
        last = link.timestamp
    }
}
#endif
