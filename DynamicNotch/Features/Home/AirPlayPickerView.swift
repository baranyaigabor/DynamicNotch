import AVKit
import CoreAudio
import SwiftUI

struct AudioOutput: Identifiable, Equatable {
    let id: AudioObjectID
    let name: String
    let transport: UInt32

    var symbol: String {
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            name.localizedCaseInsensitiveContains("airpods") ? "airpods" : "headphones"
        case kAudioDeviceTransportTypeAirPlay: "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: "tv"
        case kAudioDeviceTransportTypeBuiltIn: "laptopcomputer"
        default: "hifispeaker"
        }
    }
}

/// System output devices. Listens only while the picker is on screen.
@MainActor @Observable
final class AudioOutputService {
    private(set) var outputs: [AudioOutput] = []
    private(set) var current: AudioObjectID?
    @ObservationIgnored private var listeners: [AudioListener] = []

    private static let system = AudioObjectID(kAudioObjectSystemObject)

    func start() {
        reload()
        listeners = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice].map {
            AudioListener(Self.system, AudioProperty.address($0)) { [weak self] in self?.reload() }
        }
    }

    func stop() { listeners = [] }

    func select(_ output: AudioOutput) {
        AudioProperty.set(Self.system, AudioProperty.address(kAudioHardwarePropertyDefaultOutputDevice), output.id)
    }

    private func reload() {
        current = AudioProperty.defaultOutput
        outputs = AudioProperty.objects(Self.system, AudioProperty.address(kAudioHardwarePropertyDevices)).compactMap { id in
            let streams = AudioProperty.address(kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput)
            let eligible = AudioProperty.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, kAudioObjectPropertyScopeOutput)
            guard !AudioProperty.objects(id, streams).isEmpty, AudioProperty.get(id, eligible, UInt32(1)) != 0,
                  let name = AudioProperty.string(id, kAudioObjectPropertyName) else { return nil }
            let transport = AudioProperty.get(id, AudioProperty.address(kAudioDevicePropertyTransportType), UInt32(0)) ?? 0
            return AudioOutput(id: id, name: name, transport: transport)
        }
    }
}

struct AirPlayPickerView: View {
    @State private var service = AudioOutputService()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Output").font(.system(size: 13, weight: .semibold))
                Spacer()
                RoutePicker().frame(width: 24, height: 24).help("AirPlay")
            }
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(service.outputs) { output in
                        Button { service.select(output) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: output.symbol).frame(width: 20)
                                Text(output.name).lineLimit(1)
                                Spacer(minLength: 4)
                                if output.id == service.current {
                                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(.blue)
                                }
                            }
                            .font(.system(size: 12))
                            .padding(.horizontal, 8)
                            .frame(height: 28)
                            .contentShape(.rect)
                        }
                        .buttonStyle(IslandButtonStyle(cornerRadius: 8))
                        .accessibilityAddTraits(output.id == service.current ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.never)
        }
        .onAppear { service.start() }
        .onDisappear { service.stop() }
    }
}

private struct RoutePicker: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        view.setRoutePickerButtonColor(.white, for: .normal)
        return view
    }
    func updateNSView(_ view: AVRoutePickerView, context: Context) {}
}
