import SwiftUI

/// Header button of the open notch. Only shown during a call or while muted.
struct MicMuteButton: View {
    @Environment(AppServices.self) private var services
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: mic.isMuted)
        .help(mic.isMuted ? "Unmute all microphones" : "Mute all microphones")
    }

    @ViewBuilder private var buttonContent: some View {
        if mic.isMuted, mic.audibleDevice != nil {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 24)
                .background(.red, in: .capsule)
                .contentShape(.capsule)
        } else if mic.isMuted {
            HStack(spacing: 4) {
                Image(systemName: "mic.slash.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text("Muted")
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .frame(minHeight: 24, maxHeight: 24)
            .background(.red, in: .capsule)
            .contentShape(.capsule)
        } else {
            Image(systemName: "mic.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 34, height: 24)
                .background(.orange.opacity(0.18), in: .capsule)
                .contentShape(.capsule)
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
            Image(systemName: "mic.slash.fill").foregroundStyle(.red).accessibilityLabel("All microphones muted")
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
