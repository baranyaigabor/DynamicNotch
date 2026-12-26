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
    /// automation it does not like, so nothing is ever run with that account from here.
    var opensApp: Bool { self == .antigravity }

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
        // A small script that the T3 Code app writes to start itself.
        case .t3code: return installedApp() != nil
        case .antigravity: return false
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

/// Antigravity's documented link, which opens the app with the text filled in.
enum AntigravityLink {
    static func url(prompt: String) -> URL? {
        // Everything else is escaped: a bare plus would arrive as a space, and an ampersand would cut the text off.
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return prompt.addingPercentEncoding(withAllowedCharacters: plain).flatMap { URL(string: "antigravity://open?prompt=\($0)") }
    }

    /// Goes to Google's app by its location, so no other program can answer the link.
    @MainActor static func open(prompt: String) -> Bool {
        guard let app = AgentProvider.antigravity.installedApp(), let url = url(prompt: prompt) else { return false }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}
