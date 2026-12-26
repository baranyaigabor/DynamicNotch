import AppKit
import Security

/// The app that belongs to each tool, and whether a program really comes from its maker.
extension AgentProvider {
    var bundleID: String {
        switch self {
        case .claude: "com.anthropic.claudefordesktop"
        case .codex: "com.openai.codex"
        case .antigravity: "com.google.antigravity"
        case .t3code: "com.t3tools.t3code"
        }
    }

    /// The team in the maker's Developer ID.
    private var team: String {
        switch self {
        case .claude: "Q6L2SF6YDW"
        case .codex: "2DC432GLL2"
        case .antigravity: "EQHXZ8M8AV"
        case .t3code: "ARK85ZXQ4Z"
        }
    }

    /// The task is only written into the app, where the user reads it and presses send. Google suspends accounts for
    /// automation it does not like, so nothing is ever run with that account from here. T3 Code could do just that
    /// when a project's default model is one of Antigravity's, and it would run with its own, wider permissions.
    var opensApp: Bool { self == .antigravity || self == .t3code }

    /// Nil when it is not installed. A copy in the Trash, or one somebody else signed, does not count.
    func installedApp() -> URL? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              !url.path.contains("/.Trash/"), isSigned(url) else { return nil }
        return url
    }

    /// Only the maker's own, unmodified program is ever started: a wrapper or proxy could misuse the account.
    /// macOS itself refuses to run a signed program whose contents were changed.
    func isOfficial(_ executable: URL) -> Bool {
        let path = AgentTools.realPath(executable.path)
        switch self {
        case .claude where path.contains("/node_modules/@anthropic-ai/claude-code/"): return true
        case .codex where path.contains("/node_modules/@openai/codex/"): return true
        case .antigravity, .t3code: return false
        default: return isSigned(URL(fileURLWithPath: path))
        }
    }

    private func isSigned(_ url: URL) -> Bool {
        var code: SecStaticCode?, requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateExecutable | kSecCSDoNotValidateResources), requirement) == errSecSuccess
    }
}

/// The documented links that open these apps with the text filled in. Neither sends anything by itself.
enum AgentLink {
    static func url(_ provider: AgentProvider, prompt: String) -> URL? {
        let start: String
        switch provider {
        case .antigravity: start = "antigravity://open?prompt="
        case .t3code: start = "t3code://new?prompt="
        case .claude, .codex: return nil
        }
        // Everything else is escaped: a bare plus would arrive as a space, and an ampersand would cut the text off.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return prompt.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: start + $0) }
    }

    /// Goes to the maker's app by its location, so no other program can answer the link.
    @MainActor static func open(_ provider: AgentProvider, prompt: String) -> Bool {
        guard let app = provider.installedApp(), let url = url(provider, prompt: prompt) else { return false }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}
