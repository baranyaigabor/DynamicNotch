import SwiftUI

/// Four bars animated by Core Animation in the render server, so the app itself
/// spends no CPU per frame. Paused playback removes the animation completely.
struct WaveformView: NSViewRepresentable {
    let isPlaying: Bool
    let isLowPower: Bool

    func makeNSView(context: Context) -> BarsView { BarsView() }
    func updateNSView(_ view: BarsView, context: Context) { view.update(playing: isPlaying, lowPower: isLowPower) }

    final class BarsView: NSView {
        private let bars = (0..<4).map { _ in CALayer() }
        private var configuration: [Bool] = []

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for bar in bars {
                bar.backgroundColor = NSColor.white.cgColor
                bar.cornerRadius = 1.5
                layer?.addSublayer(bar)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override var intrinsicContentSize: NSSize { NSSize(width: 21, height: 16) }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (index, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: 3, height: bounds.height)
                bar.position = CGPoint(x: bounds.midX + (CGFloat(index) - 1.5) * 6, y: bounds.midY)
                bar.transform = CATransform3DMakeScale(1, 0.25, 1)
            }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { bars.forEach { $0.removeAllAnimations() }; configuration = [] }
        }

        func update(playing: Bool, lowPower: Bool) {
            guard configuration != [playing, lowPower] else { return }
            configuration = [playing, lowPower]
            bars.forEach { $0.removeAllAnimations() }
            guard playing else { return }
            let shapes: [[Double]] = [[0.3, 0.9, 0.45, 0.7, 0.3], [0.6, 0.35, 1, 0.5, 0.6], [0.4, 0.8, 0.3, 0.95, 0.4], [0.7, 0.4, 0.75, 0.3, 0.7]]
            for (index, bar) in bars.enumerated() {
                let animation = CAKeyframeAnimation(keyPath: "transform.scale.y")
                animation.values = shapes[index]
                animation.duration = 0.9 + Double(index) * 0.13
                animation.repeatCount = .infinity
                animation.calculationMode = .cubic
                animation.preferredFrameRateRange = lowPower
                    ? CAFrameRateRange(minimum: 10, maximum: 30, preferred: 15)
                    : CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
                bar.add(animation, forKey: "wave")
            }
        }
    }
}
