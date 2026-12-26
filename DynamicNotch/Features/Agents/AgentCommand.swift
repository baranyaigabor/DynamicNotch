import Foundation

extension AgentProvider {
    /// T3 Code applies its own permission settings, so neither `AgentTask.mayEdit` nor the files-or-web rule can be promised.
    var controlsPermissions: Bool { self == .t3code }
    var requiresFolder: Bool { self == .t3code }

    /// Stopping the client does not stop a thread that T3 Code already started.
    var leftover: String {
        self == .t3code ? " The thread may still be running in T3 Code, and running the task again starts another thread. Check T3 Code first." : ""
    }

    var executableNames: [String] {
        switch self {
        case .claude: ["claude"]
        case .codex: ["codex"]
        case .antigravity: []
        case .t3code: ["t3"]
        }
    }

    var signInHint: String {
        switch self {
        case .claude: "Run claude in Terminal and sign in with /login."
        case .codex: "Run codex login in Terminal."
        case .antigravity: "Sign in in the Antigravity app."
        case .t3code: "Sign in to the provider in T3 Code."
        }
    }
}

/// How one task is handed to an official tool. The prompt always goes through standard input,
/// so no prompt can be mistaken for an option and none shows up in the process list.
/// A task gets its folder or the web, never both, so an injected web page has no files to carry away.
struct AgentCommand: Equatable, Sendable {
    var arguments: [String]
    var input: Data

    /// `usesWeb` is the task without a folder, and `folder` is then the empty scratch folder.
    /// `settings` is Claude Code's own user settings file. It is passed along by path and never opened here.
    init(provider: AgentProvider, prompt: String, folder: URL, usesWeb: Bool, mayEdit: Bool,
         settings: URL? = nil, codex: CodexSandbox = CodexSandbox()) {
        input = Data(prompt.utf8)
        let edits = mayEdit && !usesWeb
        switch provider {
        case .claude:
            // Without a folder there are no file tools at all: the user's settings can open more directories to
            // them, even in restricted mode. With a folder those extra directories stay reachable, without the web.
            let tools = usesWeb ? ["WebFetch", "WebSearch"] : ["Read", "Glob", "Grep"] + (edits ? ["Edit", "Write"] : [])
            arguments = ["-p", "--output-format", "json", "--no-session-persistence"] + Self.claudeIsolation(settings: settings) + [
                "--strict-mcp-config", "--disable-slash-commands",
                "--permission-mode", edits ? "acceptEdits" : "dontAsk", "--permission-prompts", "none",
                "--tools", tools.joined(separator: ","),
            ] + (usesWeb ? ["--allowedTools", "WebFetch,WebSearch"] : [])
        case .codex:
            arguments = codex.arguments(folder: folder, usesWeb: usesWeb, mayEdit: mayEdit)
        case .antigravity:
            // Never started from here, see `AgentProvider.opensApp`.
            (arguments, input) = ([], Data())
        case .t3code:
            arguments = ["thread", "start", folder.path, "-", "--wait", "--json"]
        }
    }

    /// No command tools, files confined to the working folder, no hooks or plugins.
    /// Restricted mode skips the user settings, where a sign-in can live, so they are handed back by path.
    static func claudeIsolation(settings: URL?) -> [String] {
        ["--restricted", "--safe-mode"] + (settings.map { ["--settings", $0.path] } ?? [])
    }
}
