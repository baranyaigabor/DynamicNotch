import SwiftUI

/// Rotating Apple Intelligence style rim. A conic gradient behind a stroked mask,
/// animated by the render server. The view exists only while Siri is docked.
struct SiriAuraView: NSViewRepresentable {
    let geometry: NotchGeometry
    let isLowPower: Bool

    func makeNSView(context: Context) -> AuraView { AuraView() }

    func updateNSView(_ view: AuraView, context: Context) {
        view.lowPower = isLowPower
        view.makePath = { [geometry] rect in
            switch geometry.mode {
            case .notch: NotchShape(topRadius: geometry.topRadius(for: .siriAura), bottomRadius: geometry.bottomRadius(for: .siriAura)).path(in: rect).cgPath
            case .island: PillShape(radius: geometry.bottomRadius(for: .siriAura)).path(in: rect).cgPath
            }
        }
        view.needsLayout = true
    }

    final class AuraView: NSView {
        /// Glow room around the surface.
        static let margin: CGFloat = 20
        var makePath: ((CGRect) -> CGPath)?
        var lowPower = false { didSet { if lowPower != oldValue { restart() } } }

        private let gradient = CAGradientLayer()
        private let strokes: [(layer: CAShapeLayer, width: CGFloat, opacity: Float)] = [
            (CAShapeLayer(), 26, 0.10), (CAShapeLayer(), 14, 0.22), (CAShapeLayer(), 7, 0.45), (CAShapeLayer(), 2.5, 1),
        ]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            gradient.colors = [NSColor.cyan, .systemPurple, .magenta, .orange, .systemPink, .systemBlue, .cyan].map(\.cgColor)
            layer?.addSublayer(gradient)
            let mask = CALayer()
            for stroke in strokes {
                stroke.layer.fillColor = nil
                stroke.layer.strokeColor = NSColor.black.cgColor
                stroke.layer.lineWidth = stroke.width
                stroke.layer.opacity = stroke.opacity
                mask.addSublayer(stroke.layer)
            }
            layer?.mask = mask
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // A square large enough to cover the view at every angle.
            let side = hypot(bounds.width, bounds.height)
            gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            gradient.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer?.mask?.frame = bounds
            let path = makePath?(bounds.insetBy(dx: Self.margin, dy: Self.margin))
            for stroke in strokes { stroke.layer.frame = bounds; stroke.layer.path = path }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window == nil ? gradient.removeAllAnimations() : restart()
        }

        private func restart() {
            gradient.removeAllAnimations()
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = 2 * Double.pi
            spin.duration = 5
            spin.repeatCount = .infinity
            spin.preferredFrameRateRange = lowPower
                ? CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
                : CAFrameRateRange(minimum: 30, maximum: 120, preferred: 60)
            gradient.add(spin, forKey: "spin")
            guard !lowPower else { return }
            let pulse = CABasicAnimation(keyPath: "opacity")
            pulse.fromValue = 0.75
            pulse.toValue = 1
            pulse.duration = 1.4
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            gradient.add(pulse, forKey: "pulse")
        }
    }
}
