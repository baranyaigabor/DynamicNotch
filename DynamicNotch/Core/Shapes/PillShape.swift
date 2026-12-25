import SwiftUI

/// Floating Dynamic Island capsule for displays without a notch.
struct PillShape: Shape {
    var radius: CGFloat

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let r = max(0, min(radius, rect.height / 2, rect.width / 2))
        return Path(roundedRect: rect, cornerRadius: r, style: .continuous)
    }
}
