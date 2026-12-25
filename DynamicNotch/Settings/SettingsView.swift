import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Modules", systemImage: "square.grid.2x2") { ModuleSettings() }
            Tab("Permissions", systemImage: "hand.raised") { PermissionSettings() }
        }
        .frame(width: 480, height: 520)
    }
}

private struct GeneralSettings: View {
    @Environment(AppServices.self) private var services
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section("Appearance") {
                Picker("Theme", selection: $settings.theme) { ForEach(Theme.allCases) { Text($0.title).tag($0) } }
                Picker("Show on", selection: $settings.displayMode) { ForEach(DisplayMode.allCases) { Text($0.title).tag($0) } }
                Picker("Shape on displays without a notch", selection: $settings.externalStyle) { ForEach(ExternalStyle.allCases) { Text($0.title).tag($0) } }
            }
            Section("Behavior") {
                Toggle("Open on hover", isOn: $settings.opensOnHover)
                LabeledContent("Hover delay") {
                    Slider(value: $settings.hoverDelay, in: 0...0.6, step: 0.02) { Text("Hover delay") }.labelsHidden()
                    Text("\(Int((settings.hoverDelay * 1000).rounded())) ms").monospacedDigit().frame(width: 52, alignment: .trailing)
                }
                .disabled(!settings.opensOnHover)
                Toggle(isOn: $settings.haptics) {
                    Text("Haptic feedback")
                    Text("Needs a Force Touch trackpad.")
                }
                Toggle("Hide in full screen", isOn: $settings.hidesInFullscreen)
                Toggle("Launch at login", isOn: Binding(get: { launchesAtLogin }, set: setLogin))
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
        }
        .formStyle(.grouped)
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct ModuleSettings: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section("Home") {
                Toggle("Now Playing", isOn: $settings.media)
                Toggle(isOn: $settings.onlineLyrics) {
                    Text("Lyrics")
                    Text("Sends the song title, artist, album and length to lrclib.net. Only for music apps.")
                }
                Toggle("Calendar", isOn: $settings.calendar)
                Toggle("Meeting countdown with Join button", isOn: $settings.meetingCountdown)
            }
            Section("Shelf") { Toggle("Open when dragging files", isOn: $settings.opensOnDrag) }
            Section("Live Activities") {
                Toggle("Camera, microphone and screen recording", isOn: $settings.privacyIndicators)
                Toggle("Downloads", isOn: $settings.downloads)
                Toggle(isOn: $settings.menuBarBridge) {
                    Text("Mirror menu bar Live Activities")
                    Text("Experimental. macOS may show an indicator while this is on.")
                }
            }
            Section("System feedback") {
                Toggle("Volume", isOn: $settings.volumeHUD)
                Toggle("Brightness", isOn: $settings.brightnessHUD)
                Toggle("Power and low battery", isOn: $settings.batteryHUD)
                Toggle("Bluetooth devices", isOn: $settings.bluetoothHUD)
            }
            Section("Siri and Spotlight") {
                Toggle("Dock below the notch", isOn: $settings.siriDocking)
                Toggle("Colored aura for Siri", isOn: $settings.siriAura).disabled(!settings.siriDocking)
            }
        }
        .formStyle(.grouped)
    }
}

private struct PermissionSettings: View {
    var body: some View { Form { PermissionRows() }.formStyle(.grouped) }
}

struct PermissionRows: View {
    @Environment(AppServices.self) private var services
    @State private var trusted = Accessibility.isTrusted

    var body: some View {
        Section {
            row("Calendar", "Shows your events and meeting countdowns.", granted: services.calendar.isAuthorized) {
                Task { await services.calendar.requestAccess() }
            }
            row("Accessibility", "Docks Siri and Spotlight below the notch.", granted: trusted) { Accessibility.request() }
        } footer: {
            Text("Bluetooth and the Downloads folder are requested by macOS when those modules start.")
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in trusted = Accessibility.isTrusted }
    }

    private func row(_ title: String, _ detail: String, granted: Bool, action: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted { Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button("Allow…", action: action) }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}
