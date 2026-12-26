import SwiftUI

struct SystemHUDView: View {
    let type: HUDType
    let cameraWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 12)
            Color.clear.frame(width: cameraWidth)
            trailing.frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 14)
        }
        .font(.system(size: 12, weight: .semibold).monospacedDigit())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var leading: some View {
        switch type {
        case .volume(let level, let muted):
            label("Volume", muted ? "speaker.slash.fill" : "speaker.wave.3.fill", .white, variable: muted ? 0 : level)
        case .brightness(let level): label("Brightness", "sun.max.fill", .yellow, variable: level)
        case .battery(let percent, _, let pluggedIn):
            label(pluggedIn ? "Charging" : percent <= 20 ? "Low Battery" : "On Battery",
                  pluggedIn ? "bolt.fill" : "battery.25percent", pluggedIn ? .green : percent <= 20 ? .red : .white)
        case .bluetooth(let name, let symbol, _, _): label(name, symbol, .white)
        case .agent(let name, _): label(name, "sparkles", .purple)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch type {
        case .volume(let level, let muted): LevelBar(level: muted ? 0 : level, tint: .white)
        case .brightness(let level): LevelBar(level: level, tint: .yellow)
        case .battery(let percent, _, let pluggedIn): Text("\(percent)%").foregroundStyle(pluggedIn ? .green : percent <= 20 ? .red : .white)
        case .agent(_, let failed): Text(failed ? "Failed" : "Done").foregroundStyle(failed ? .red : .green)
        case .bluetooth(_, _, let battery, let connected):
            if let battery { Text("\(battery)%").foregroundStyle(battery <= 20 ? .red : .green) } else {
                Text(connected ? "Connected" : "Disconnected").foregroundStyle(.secondary).minimumScaleFactor(0.8)
            }
        }
    }

    private func label(_ title: String, _ symbol: String, _ tint: Color, variable: Double? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol, variableValue: variable).foregroundStyle(tint).frame(width: 18)
            Text(title).lineLimit(1)
        }
    }
}

private struct LevelBar: View {
    let level: Double
    let tint: Color

    var body: some View {
        ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.2))
            Capsule().fill(tint).frame(width: 76 * min(1, max(0, level)))
        }
        .frame(width: 76, height: 5)
        .accessibilityElement()
        .accessibilityLabel(Text(level, format: .percent.precision(.fractionLength(0))))
    }
}
