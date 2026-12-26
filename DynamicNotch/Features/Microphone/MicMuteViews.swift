import SwiftUI

/// Header button of the open notch. Only shown during a call or while muted.
struct MicMuteButton: View {
    @Environment(AppServices.self) private var services
    private var mic: MicMuteService { services.microphone }

    var body: some View {
        if let device = mic.audibleDevice, mic.isMuted {
            // The warning itself is not a button: a click on it must not turn every microphone on.
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: -1) {
                    Text("STILL HEARD").font(.system(size: 6.5, weight: .heavy)).tracking(0.25).opacity(0.8)
                    Text(MicMuteStyle.shortName(device)).font(.system(size: 8.5, weight: .semibold)).lineLimit(1).truncationMode(.tail)
                }
                .foregroundStyle(.black)
                .accessibilityElement()
                .accessibilityLabel("Warning: \(device) can still be heard")
                .help("macOS cannot mute \(device). Mute yourself in the call, or choose another microphone there.")
                button.accessibilityLabel("Unmute all microphones")
            }
            .padding(.leading, 9)
            .frame(maxWidth: 118, minHeight: 24, maxHeight: 24)
            .fixedSize(horizontal: true, vertical: false)
            .background(MicMuteStyle.warning, in: .capsule)
        } else if mic.isInCall || mic.isMuted {
            button.accessibilityLabel(mic.isMuted ? "All microphones muted. Unmute" : "Microphone live. Mute all microphones")
        }
    }

    private var button: some View {
        Button {
            Haptics.tap(services.settings)
            mic.toggle()
        } label: {
            buttonContent
        }
        .buttonStyle(IslandButtonStyle(cornerRadius: 12))
        .help(mic.isMuted ? "Unmute all microphones" : "Mute all microphones")
    }

    /// The same pill live and muted, so that the line is drawn across the microphone the user just clicked.
    private var buttonContent: some View {
        let isWarning = mic.isMuted && mic.audibleDevice != nil
        // Solid, because the gap beside the line has the same color.
        let pill = mic.isMuted ? Color(red: 0.24, green: 0.065, blue: 0.055) : Color(red: 0.18, green: 0.105, blue: 0.035)
        return MicGlyph(isMuted: mic.isMuted, background: pill)
            .frame(width: isWarning ? 28 : 34, height: 24)
            .background(pill, in: .capsule)
            .contentShape(.capsule)
            .animation(.easeOut(duration: 0.25), value: mic.isMuted)
    }
}

/// An orange microphone that a red line strikes through while muted.
struct MicGlyph: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isMuted: Bool
    var background = Color.black
    /// For a place that only shows up with the muting: the line is drawn as it appears.
    var drawsOnAppear = false
    @State private var line: CGFloat?

    private var target: CGFloat { isMuted ? 1 : 0 }

    var body: some View {
        let drawn = line ?? (drawsOnAppear && !reduceMotion ? 0 : target)
        Image(systemName: "mic.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.orange)
            .symbolEffect(.bounce.down, options: .speed(1.4), value: reduceMotion ? false : isMuted)
            .overlay {
                // A gap on both sides keeps the line apart from the microphone. Painted, not cut out:
                // masks and blend modes break while the symbol bounces.
                Strike(drawn: drawn, width: 4.4).fill(background)
                Strike(drawn: drawn, width: 1.9).fill(.red)
            }
        .onAppear { draw(animated: drawsOnAppear) }
        .onChange(of: isMuted) { draw(animated: true) }
    }

    private func draw(animated: Bool) {
        withAnimation(!animated ? nil : reduceMotion ? .easeOut(duration: 0.12) : isMuted ? .spring(response: 0.34, dampingFraction: 0.82).delay(0.05) : .easeIn(duration: 0.18)) { line = target }
    }

    /// The line from the top left to the bottom right.
    private struct Strike: Shape {
        var drawn: CGFloat
        let width: CGFloat
        var animatableData: CGFloat { get { drawn } set { drawn = newValue } }

        func path(in rect: CGRect) -> Path {
            // A round cap would leave a dot where nothing is drawn yet.
            guard drawn > 0.01 else { return Path() }
            let start = CGPoint(x: rect.midX - 6.25, y: rect.midY - 6.5)
            return Path { path in
                path.move(to: start)
                path.addLine(to: CGPoint(x: start.x + 12.5 * drawn, y: start.y + 13 * drawn))
            }.strokedPath(StrokeStyle(lineWidth: width, lineCap: .round))
        }
    }
}

enum MicMuteStyle {
    static let warning = Color(red: 1.0, green: 0.72, blue: 0.18)

    /// "iPhone 15 Pro Microphone" is too long here, and the symbol already says what it is.
    static func shortName(_ device: String) -> String { device.replacing(/\s+Microphone$/, with: "") }
}

/// Left wing of the compact notch while muted. Names a microphone that can still be heard.
struct MicMuteLeading: View {
    @Environment(AppServices.self) private var services
    /// The round bubble next to a ringing timer has no room for a name.
    var showsName = true

    var body: some View {
        if let device = services.microphone.audibleDevice {
            HStack(spacing: 3) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10, weight: .bold))
                if showsName { Text(MicMuteStyle.shortName(device)).font(.system(size: 10, weight: .semibold)).lineLimit(1).truncationMode(.tail) }
            }
            .foregroundStyle(MicMuteStyle.warning)
            .padding(.horizontal, showsName ? 6 : 0)
            .accessibilityElement()
            .accessibilityLabel("Warning: \(device) can still be heard")
            .help("\(device) can still be heard")
        } else {
            MicGlyph(isMuted: true, drawsOnAppear: true).accessibilityElement().accessibilityLabel("All microphones muted")
        }
    }
}

/// Right wing of the compact notch while muted.
struct MicMuteTrailing: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        Button("Unmute") {
            Haptics.tap(services.settings)
            services.microphone.toggle()
        }
        .buttonStyle(CapsuleButtonStyle(tint: .red))
        .accessibilityLabel("Unmute all microphones")
    }
}
