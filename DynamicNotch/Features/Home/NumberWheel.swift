import SwiftUI

/// One column of the timer picker. It turns endlessly, snaps to a number and taps at each one.
/// The column under the pointer gets the green outline the Watch gives to the one the crown turns.
struct NumberWheel: View {
    @Environment(AppServices.self) private var services
    let title: String
    let spokenUnit: String
    let count: Int
    @Binding var value: Int
    @State private var position: ScrollPosition
    @State private var centered: Int
    @State private var isSettled = false
    @State private var isHovered = false

    nonisolated static let rowHeight: CGFloat = 26
    /// Turns in each direction, which no swipe reaches.
    private static let turns = 100
    private var rows: Int { count * (2 * Self.turns + 1) }

    init(title: String, spokenUnit: String, count: Int, value: Binding<Int>) {
        self.title = title
        self.spokenUnit = spokenUnit
        self.count = count
        _value = value
        let row = Self.turns * count + value.wrappedValue
        _centered = State(initialValue: row)
        _position = State(initialValue: ScrollPosition(y: Self.offset(of: row)))
    }

    /// Three rows are visible, so the middle one starts a row below the top.
    static func offset(of row: Int) -> CGFloat { CGFloat(row - 1) * rowHeight }
    static func row(atMiddle y: CGFloat) -> Int { Int((y / rowHeight).rounded(.down)) }

    var body: some View {
        VStack(spacing: 3) {
            Text(title).font(.system(size: 8, weight: .semibold, design: .rounded)).foregroundStyle(isHovered ? .green : .secondary)
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) { ForEach(0..<rows, id: \.self, content: row) }.scrollTargetLayout()
            }
            .scrollIndicators(.never)
            .scrollPosition($position)
            .scrollTargetBehavior(.viewAligned)
            .onScrollGeometryChange(for: Int.self) { Self.row(atMiddle: $0.visibleRect.midY) } action: { _, row in
                guard isSettled, row != centered, (0..<rows).contains(row) else { return }
                centered = row
                value = row % count
                Haptics.detent(services.settings)
            }
            .frame(width: 62, height: Self.rowHeight * 3)
            .mask {
                LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black, location: 0.34),
                                       .init(color: .black, location: 0.66), .init(color: .black.opacity(0.1), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .background(.white.opacity(0.07), in: .rect(cornerRadius: 12, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isHovered ? .green : .white.opacity(0.14), lineWidth: 1.5) }
            .contentShape(.rect)
            .onHover { isHovered = $0 }
        }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        // The first layout may still move the offset; that is not the user turning the wheel.
        .task {
            position.scrollTo(y: Self.offset(of: centered))
            try? await Task.sleep(for: .milliseconds(150))
            isSettled = true
        }
        .accessibilityElement()
        .accessibilityLabel(spokenUnit)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { turn(to: centered + ($0 == .increment ? 1 : -1)) }
    }

    private func row(_ index: Int) -> some View {
        Text(String(format: "%02d", index % count))
            .font(.system(size: 22, weight: .medium, design: .rounded).monospacedDigit())
            .foregroundStyle(index == centered ? .white : .secondary)
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            // Rows turn away from the viewer towards the edges.
            .visualEffect { content, geometry in
                let frame = geometry.frame(in: .scrollView), distance = (frame.midY - Self.rowHeight * 1.5) / Self.rowHeight
                return content.scaleEffect(1 - min(abs(distance), 1.5) * 0.22)
            }
            .contentShape(.rect)
            .onTapGesture { turn(to: index) }
    }

    private func turn(to row: Int) {
        guard row != centered, (0..<rows).contains(row) else { return }
        withAnimation(.smooth(duration: 0.25)) { position.scrollTo(y: Self.offset(of: row)) }
    }
}
