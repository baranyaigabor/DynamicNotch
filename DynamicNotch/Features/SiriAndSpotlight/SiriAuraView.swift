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
        /// Room for the glow around the surface.
        static let margin: CGFloat = 16
        var makePath: ((CGRect) -> CGPath)?
        var lowPower = false { didSet { if lowPower != oldValue { restart() } } }

        private let gradient = CAGradientLayer()
        /// Stretches the round gradient to the wide surface, so every color gets its share.
        private let stage = CALayer()
        /// A bright line on the edge and one soft falloff. Half of each lies behind the surface.
        private let strokes: [(layer: CAShapeLayer, width: CGFloat, blur: CGFloat)] = [(CAShapeLayer(), 4, 5), (CAShapeLayer(), 3, 0)]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            gradient.colors = [0x32D7FF, 0x5E7BFF, 0xB35CFF, 0xFF4FD8, 0xFF7A59, 0xFFB340, 0xFF4FD8, 0x8A6BFF, 0x32D7FF].map(Self.color)
            stage.addSublayer(gradient)
            layer?.addSublayer(stage)
            let mask = CALayer()
            for stroke in strokes {
                stroke.layer.fillColor = nil
                stroke.layer.strokeColor = NSColor.black.cgColor
                stroke.layer.lineWidth = stroke.width
                if stroke.blur > 0 {
                    stroke.layer.shadowColor = NSColor.black.cgColor
                    stroke.layer.shadowOffset = .zero
                    stroke.layer.shadowRadius = stroke.blur
                    stroke.layer.shadowOpacity = 0.9
                }
                mask.addSublayer(stroke.layer)
            }
            // Only the colors move, so the blurred mask is drawn once.
            mask.shouldRasterize = true
            layer?.mask = mask
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        private static func color(_ hex: Int) -> CGColor {
            CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // The square covers the view at every angle once the stage is stretched.
            let side = bounds.height * 2.squareRoot()
            stage.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            stage.position = CGPoint(x: bounds.midX, y: bounds.midY)
            stage.transform = CATransform3DMakeScale(bounds.width / max(bounds.height, 1), 1, 1)
            gradient.bounds = stage.bounds
            gradient.position = CGPoint(x: side / 2, y: side / 2)
            layer?.mask?.frame = bounds
            layer?.mask?.rasterizationScale = window?.backingScaleFactor ?? 2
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
