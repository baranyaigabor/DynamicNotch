import SwiftUI

/// Rotating Apple Intelligence style rim. Takes part in the size animation of the surface,
/// so the light stays on its edge.
struct SiriAuraView: View, Animatable {
    /// Room for the glow around the surface.
    static let margin: CGFloat = 16
    let mode: NotchGeometry.Mode
    let isActive: Bool
    let isLowPower: Bool
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    var body: some View {
        AuraLayer(mode: mode, isActive: isActive, isLowPower: isLowPower, topRadius: topRadius, bottomRadius: bottomRadius)
    }
}

/// A conic gradient behind a stroked mask, animated by the render server.
/// Nothing is drawn or animated while it is inactive.
private struct AuraLayer: NSViewRepresentable {
    let mode: NotchGeometry.Mode
    let isActive: Bool
    let isLowPower: Bool
    let topRadius: CGFloat
    let bottomRadius: CGFloat

    func makeNSView(context: Context) -> AuraView { AuraView() }

    func updateNSView(_ view: AuraView, context: Context) {
        view.lowPower = isLowPower
        view.isActive = isActive
        view.makePath = { [mode, topRadius, bottomRadius] rect in
            switch mode {
            case .notch: NotchShape(topRadius: topRadius, bottomRadius: bottomRadius).path(in: rect).cgPath
            case .island: PillShape(radius: bottomRadius).path(in: rect).cgPath
            }
        }
        view.needsLayout = true
    }

    final class AuraView: NSView {
        var makePath: ((CGRect) -> CGPath)?
        var lowPower = false { didSet { if lowPower != oldValue { restart() } } }
        var isActive = false { didSet { if isActive != oldValue { activityChanged() } } }
        private var rest: Task<Void, Never>?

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
            stage.isHidden = true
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
            guard !stage.isHidden else { return }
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
            let path = makePath?(bounds.insetBy(dx: SiriAuraView.margin, dy: SiriAuraView.margin))
            for stroke in strokes { stroke.layer.frame = bounds; stroke.layer.path = path }
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window == nil ? gradient.removeAllAnimations() : restart()
        }

        private func activityChanged() {
            rest?.cancel()
            if isActive {
                stage.isHidden = false
                needsLayout = true
                return restart()
            }
            // The colors keep turning until the view has faded out.
            rest = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, let self else { return }
                stage.isHidden = true
                gradient.removeAllAnimations()
            }
        }

        private func restart() {
            gradient.removeAllAnimations()
            guard window != nil, !stage.isHidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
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
