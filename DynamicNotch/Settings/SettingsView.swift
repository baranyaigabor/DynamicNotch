import ServiceManagement
import SwiftUI

enum SettingsPane: CaseIterable {
    case general, home, agents, activities, siri, permissions, shortcuts, about

    var title: String {
        switch self {
        case .general: "General"
        case .home: "Home"
        case .agents: "Agents"
        case .activities: "Activities"
        case .siri: "Siri"
        case .permissions: "Permissions"
        case .shortcuts: "Shortcuts"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .home: "house"
        case .agents: AppSymbol.agentOutline
        case .activities: "waveform"
        // The Siri symbol came with macOS 26.
        case .siri: if #available(macOS 26, *) { "siri" } else { "apple.intelligence" }
        case .permissions: "hand.raised"
        case .shortcuts: "hand.draw"
        case .about: "info.circle"
        }
    }

    @MainActor @ViewBuilder var content: some View {
        switch self {
        case .general: GeneralSettings()
        case .home: HomeSettings()
        case .agents: AgentSettings()
        case .activities: ActivitySettings()
        case .siri: SiriSettings()
        case .permissions: PermissionSettings()
        case .shortcuts: ShortcutSettings()
        case .about: AboutSettings()
        }
    }
}

private struct GeneralSettings: View {
    @Environment(AppServices.self) private var services
    @State private var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section {
                Toggle("Open DynamicNotch at login", isOn: Binding(get: { launchesAtLogin }, set: setLogin))
            } footer: {
                if let loginError { Text("Couldn’t change this setting. \(loginError)").foregroundStyle(.secondary) }
            }
            Section("Appearance") {
                Picker("Theme", selection: $settings.theme) { ForEach(Theme.allCases) { Text($0.title).tag($0) } }
                Picker("Show on", selection: $settings.displayMode) { ForEach(DisplayMode.allCases) { Text($0.title).tag($0) } }
                Picker("Shape on other displays", selection: $settings.externalStyle) { ForEach(ExternalStyle.allCases) { Text($0.title).tag($0) } }
                Toggle(isOn: $settings.hidesInFullscreen) {
                    Text("Hide in full screen")
                    Text("Stays visible during calls and while a timer rings.")
                }
            }
            Section("Opening") {
                Toggle("Open when the pointer enters the notch", isOn: $settings.opensOnHover)
                LabeledContent("Delay") {
                    HStack {
                        Slider(value: $settings.hoverDelay, in: 0...0.6) { Text("Delay") }.labelsHidden().frame(width: 180)
                        Text(settings.hoverDelay < 0.01 ? "None" : "\(Int((settings.hoverDelay * 1000).rounded())) ms")
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                    }
                }
                .disabled(!settings.opensOnHover)
                Toggle(isOn: $settings.haptics) {
                    Text("Haptic feedback")
                    Text("Needs a Force Touch trackpad.")
                }
            }
        }
        .formStyle(.grouped)
        // The user can also change this in System Settings.
        .onAppear { launchesAtLogin = SMAppService.mainApp.status == .enabled }
    }

    private func setLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch { loginError = error.localizedDescription }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }
}

private struct HomeSettings: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section("Now Playing") {
                Toggle("Show what is playing", isOn: $settings.media)
                Toggle(isOn: $settings.onlineLyrics) {
                    Text("Lyrics")
                    Text("Sends the song title, artist, album and length to lrclib.net, and loads who sings which line from GitHub. Only for music apps.")
                }
                .disabled(!settings.media)
            }
            Section("Calendar") {
                Toggle("Show the Calendar tab", isOn: $settings.calendar)
                Toggle(isOn: $settings.meetingCountdown) {
                    Text("Meeting countdown")
                    Text("Starts five minutes before a Zoom, Meet or Teams call, with a Join button.")
                }
                .disabled(!settings.calendar)
            }
            Section("Reminders") {
                Toggle("Show the Reminders tab", isOn: $settings.reminders)
            }
            Section("Shelf") {
                Toggle("Open when you drag a file to the notch", isOn: $settings.opensOnDrag)
                Picker("File on the left", selection: $settings.shelfOrder) { ForEach(ShelfOrder.allCases) { Text($0.title).tag($0) } }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ActivitySettings: View {
    @Environment(AppServices.self) private var services
    @State private var trusted = Accessibility.isTrusted

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section("Live Activities") {
                Toggle("Camera and microphone", isOn: $settings.privacyIndicators)
                Toggle(isOn: $settings.microphoneMute) {
                    Text("Mute button during calls")
                    Text("Mutes every microphone until the call ends or you unmute.")
                }
                Toggle(isOn: $settings.screenIndicator) {
                    Text("Screen sharing")
                    Text("macOS always shows its own button in the menu bar too.")
                }
                Toggle("Downloads", isOn: $settings.downloads)
                Toggle(isOn: $settings.menuBarBridge) {
                    Text("Live Activities from the menu bar")
                    Text("Experimental. macOS may show an indicator while this is on.")
                }
            }
            Section {
                Toggle("Volume", isOn: $settings.volumeHUD)
                Toggle("Brightness", isOn: $settings.brightnessHUD)
                Toggle("Charging and low battery", isOn: $settings.batteryHUD)
                Toggle("Bluetooth devices", isOn: $settings.bluetoothHUD)
            } header: {
                Text("System")
            } footer: {
                if !trusted, settings.volumeHUD || settings.brightnessHUD {
                    HStack {
                        Text("Without Accessibility access macOS shows its own volume and brightness too.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow…") { Accessibility.request() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .refreshesTrust($trusted)
    }
}

private struct SiriSettings: View {
    @Environment(AppServices.self) private var services
    @State private var trusted = Accessibility.isTrusted

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section {
                Toggle("Place Siri and Spotlight below the notch", isOn: $settings.siriDocking)
                Toggle("Colored glow for Siri", isOn: $settings.siriAura).disabled(!settings.siriDocking)
            } footer: {
                if !trusted {
                    HStack {
                        Text("Needs Accessibility access to work.").foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow…") { Accessibility.request() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .refreshesTrust($trusted)
    }
}

private struct PermissionSettings: View {
    @Environment(AppServices.self) private var services
    @State private var trusted = Accessibility.isTrusted

    var body: some View {
        Form {
            Section {
                row("Calendar", "Your events and meeting countdowns.", "calendar", .red, granted: services.calendar.isAuthorized) {
                    Task { await services.calendar.requestAccess() }
                }
                row("Reminders", "Your tasks for today.", "checklist", .orange, granted: services.reminders.isAuthorized) {
                    Task { await services.reminders.requestAccess() }
                }
                row("Accessibility", "Siri and Spotlight below the notch, volume and brightness only in the notch.", "accessibility", .blue, granted: trusted) { Accessibility.request() }
            } footer: {
                Text("macOS asks for Bluetooth, the Downloads folder and Automation when a feature first needs them.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .refreshesTrust($trusted)
    }

    private func row(_ title: String, _ detail: String, _ symbol: String, _ tint: Color, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tint.gradient, in: .rect(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            if granted { Text("Allowed").foregroundStyle(.secondary) } else {
                Button("Allow…", action: action).accessibilityLabel("Allow \(title)")
            }
        }
    }
}

private extension View {
    /// The user grants access in System Settings, so look again when they come back.
    func refreshesTrust(_ trusted: Binding<Bool>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted.wrappedValue = Accessibility.isTrusted
        }
    }
}

private struct ShortcutSettings: View {
    var body: some View {
        Form {
            Section("Notch") {
                LabeledContent("Open", value: "Point at it, click or swipe down")
                LabeledContent("Close", value: "Move away, or swipe up on Home and Shelf")
                LabeledContent("Switch between tabs", value: "Swipe left or right")
            }
            Section("Calendar") {
                LabeledContent("Go through the days", value: "Swipe left or right")
                LabeledContent("Go to the next or previous week", value: "Click the arrows")
            }
            Section("Shelf") {
                LabeledContent("Go through the files", value: "Swipe left or right on them, or click the arrows")
                LabeledContent("Preview a file", value: "Click it or press Space")
                LabeledContent("Move a file to another app", value: "Drag it out")
            }
            Section("Settings") {
                LabeledContent("Close this window", value: "⌘W")
                LabeledContent("Quit DynamicNotch", value: "⌘Q")
            }
        }
        .formStyle(.grouped)
    }
}

private struct AboutSettings: View {
    var body: some View {
        VStack(spacing: 16) {
            logo
                .frame(maxWidth: .infinity)
                .frame(height: 150)
                .background(.black, in: .rect(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("DynamicNotch").font(.system(size: 22, weight: .semibold))
                Text("Version \(version)").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("A Dynamic Island for every Mac.").font(.system(size: 13))
            if let url = URL(string: "https://github.com/baranyaigabor/DynamicNotch") {
                Link("View on GitHub", destination: url)
            }
            Spacer(minLength: 0)
        }
        .padding(20)
    }

    @ViewBuilder private var logo: some View {
        if let url = Bundle.main.url(forResource: "logo-white", withExtension: "svg"), let image = NSImage(contentsOf: url) {
            // The artwork fills only the middle of its square.
            Image(nsImage: image).resizable().frame(width: 280, height: 280).frame(height: 150).clipped()
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "–") (\(info?["CFBundleVersion"] as? String ?? "–"))"
    }
}
