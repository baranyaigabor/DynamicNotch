import SwiftUI

struct AgentSettings: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        @Bindable var settings = services.settings
        Form {
            Section { Toggle("Show the Agents tab", isOn: $settings.agents) }
            Section {
                let shown = AgentProvider.allCases.filter(isShown)
                ForEach(shown) { row($0) }
                if shown.isEmpty { Text("None of the supported tools is installed.").foregroundStyle(.secondary) }
                // For a command line tool in an unusual place.
                ForEach([AgentProvider.claude, .codex].filter { !shown.contains($0) }) { provider in
                    Button("Choose where \(provider.title) is installed…") { choose(provider) }.buttonStyle(.link)
                }
            } header: {
                Text("Tools")
            } footer: {
                Text("Only installed tools are listed. DynamicNotch only starts the official tools installed on this Mac, with the sign-in they already have, and never reads or stores your passwords, tokens or API keys.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task(id: settings.agents) { await services.agents.refreshAvailability() }
    }

    private func isShown(_ provider: AgentProvider) -> Bool {
        guard let state = services.agents.availability[provider] else { return false }
        return state != .missing || (hasPath(provider) && services.agents.customPaths[provider] != nil)
    }

    private func hasPath(_ provider: AgentProvider) -> Bool { provider == .claude || provider == .codex }

    private func row(_ provider: AgentProvider) -> some View {
        LabeledContent {
            if hasPath(provider) {
                if services.agents.customPaths[provider] != nil {
                    Button("Use Default") { services.agents.setCustomPath(nil, for: provider) }
                }
                Button("Choose…") { choose(provider) }
            }
        } label: {
            Text(provider.title)
            Text(state(provider))
            if let limit = limit(provider) { Text(limit) }
        }
    }

    /// What the user would not expect from the hints in the notch.
    private func limit(_ provider: AgentProvider) -> String? {
        switch provider {
        case .claude: "Also reaches folders listed as additional directories in its own settings."
        case .codex: "Always gets your global AGENTS.md instructions."
        case .antigravity: "Your text is filled in and you press send there. DynamicNotch never runs anything with your Google account."
        case .t3code: "Follows its own permission settings and uses the default model of the project, with the account behind that model."
        }
    }

    private func state(_ provider: AgentProvider) -> String {
        let path = (services.agents.executables[provider] ?? services.agents.customPaths[provider]).map { ($0.path as NSString).abbreviatingWithTildeInPath }
        return switch services.agents.availability[provider] {
        case .ready: provider.opensApp ? "Opens in the app" : "Ready · \(path ?? "")"
        case .needsCLI: provider == .t3code ? "Open T3 Code once to finish its setup." : "The app is installed, but tasks need the \(provider.title) command line tool."
        case .unofficial: "\(path ?? "This") is not the official program, so it is never started."
        case .signedOut: "Signed out. \(provider.signInHint)"
        case .missing: path.map { "Nothing to run at \($0)." } ?? "Not found. Choose where it is installed."
        case .checking, nil: "Checking…"
        }
    }

    private func choose(_ provider: AgentProvider) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        // The tools usually live in hidden folders such as ~/.local/bin.
        panel.showsHiddenFiles = true
        // The link stays valid when the tool updates itself, its target would not.
        panel.resolvesAliases = false
        panel.message = "Choose the \(provider.title) command line tool."
        if panel.runModal() == .OK, let url = panel.url { services.agents.setCustomPath(url, for: provider) }
    }
}
