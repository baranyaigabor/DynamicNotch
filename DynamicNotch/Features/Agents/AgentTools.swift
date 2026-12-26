import Foundation

/// Where the official tools are, and what they need from the environment to use their own sign-in.
struct AgentTools {
    let defaults: UserDefaults
    let home: URL
    /// Off in tests, so that tools installed on this Mac are never found.
    let searchesSystem: Bool
    private let findApp: (AgentProvider) -> URL?
    private let checkOfficial: (AgentProvider, URL) -> Bool

    init(defaults: UserDefaults = .standard, home: URL = FileManager.default.homeDirectoryForCurrentUser, searchesSystem: Bool = true,
         findApp: @escaping (AgentProvider) -> URL? = { $0.installedApp() },
         checkOfficial: @escaping (AgentProvider, URL) -> Bool = { $0.isOfficial($1) }) {
        self.findApp = findApp
        self.checkOfficial = checkOfficial
        self.defaults = defaults
        self.home = home
        self.searchesSystem = searchesSystem
    }

    private static func key(_ provider: AgentProvider) -> String { "agents.path.\(provider.rawValue)" }

    func customPath(for provider: AgentProvider) -> URL? {
        defaults.string(forKey: Self.key(provider)).map { URL(fileURLWithPath: $0) }
    }

    func setCustomPath(_ url: URL?, for provider: AgentProvider) {
        if let url { defaults.set(url.path, forKey: Self.key(provider)) } else { defaults.removeObject(forKey: Self.key(provider)) }
    }

    func app(for provider: AgentProvider) -> URL? { findApp(provider) }
    func isOfficial(_ executable: URL, for provider: AgentProvider) -> Bool { checkOfficial(provider, executable) }

    /// A chosen path is never replaced by another binary: when it is gone, the tool counts as missing.
    func executable(for provider: AgentProvider) -> URL? {
        if provider.opensApp { return nil }
        // Its command only starts the app, and stays behind when the app is removed.
        if provider == .t3code, app(for: provider) == nil { return nil }
        if let chosen = customPath(for: provider) { return isRunnable(chosen) ? chosen : nil }
        var folders = [".local/bin"]
        switch provider {
        case .claude: folders += [".claude/local", ".npm-global/bin"]
        case .codex: folders += [".npm-global/bin"]
        case .t3code: folders.insert(".t3/bin", at: 0)
        case .antigravity: break
        }
        var directories = folders.map { home.appending(path: $0) }
        if searchesSystem { directories += ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) } }
        return directories.lazy
            .flatMap { directory in provider.executableNames.map { directory.appending(path: $0) } }
            .first(where: isRunnable)
    }

    private func isRunnable(_ url: URL) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && !isFolder.boolValue
            && FileManager.default.isExecutableFile(atPath: url.path)
    }

    /// Claude Code's user settings, if there are any. Only the path is used.
    func claudeSettings(inherited: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let folder = inherited["CLAUDE_CONFIG_DIR"].map { URL(fileURLWithPath: $0) } ?? home.appending(path: ".claude")
        let file = folder.appending(path: "settings.json")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }

    /// The path with every link followed, or as given when there is nothing there.
    static func realPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Codex may read its own program. Sign-ins and keys stay closed whatever folder is chosen.
    func codexSandbox(program: String, servers: [String], nested: [String] = [],
                      inherited: [String: String] = ProcessInfo.processInfo.environment) -> CodexSandbox {
        let config = inherited["CODEX_HOME"] ?? home.appending(path: ".codex").path
        let secrets = [config + "/auth.json"] + [".ssh", ".aws", "Library/Keychains"].map { home.appending(path: $0).path }
        return CodexSandbox(readable: [CodexSandbox.programRoot(of: program)], denied: secrets.map(Self.realPath), mcpServers: servers, nested: nested)
    }

    func environment(for executable: URL) -> [String: String] {
        Self.environment(for: executable, inherited: ProcessInfo.processInfo.environment, home: home.path, user: NSUserName())
    }

    /// An app started by launchd has almost no PATH. Everything else is picked by name, so that no API key
    /// or session of another program can change which account the tool uses.
    static func environment(for executable: URL, inherited: [String: String], home: String, user: String) -> [String: String] {
        let passed = ["SHELL", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "__CF_USER_TEXT_ENCODING",
                      // Where a tool keeps its own configuration.
                      "CLAUDE_CONFIG_DIR", "CODEX_HOME", "T3CODE_HOME", "XDG_CONFIG_HOME",
                      // Networks behind a proxy.
                      "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY", "http_proxy", "https_proxy", "all_proxy", "no_proxy",
                      "NODE_EXTRA_CA_CERTS", "SSL_CERT_FILE"]
        var environment = inherited.filter { passed.contains($0.key) }
        environment["HOME"] = home
        environment["USER"] = user
        environment["LOGNAME"] = user
        var path: [String] = []
        // The tool's own folder comes first: an npm install finds its node there.
        for directory in [executable.deletingLastPathComponent().path, "\(home)/.local/bin",
                          "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"] where !path.contains(directory) {
            path.append(directory)
        }
        environment["PATH"] = path.joined(separator: ":")
        return environment
    }
}
