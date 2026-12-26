import Foundation

/// What keeps one Codex run inside its folder. Its `--sandbox` modes let every command read the whole disk, so this is
/// a permission profile instead, passed on the command line, where it wins over the user's and the folder's settings.
struct CodexSandbox: Equatable, Sendable {
    /// Codex's own program: its sandbox starts that again to read files.
    var readable: [String] = []
    /// Sign-ins and keys, which stay closed even when they lie inside the chosen folder.
    var denied: [String] = []
    /// Every configured MCP server. They run outside the sandbox, so each one is switched off.
    var mcpServers: [String] = []
    /// Settings of projects further down in the folder, relative to it. What they start later would run outside the sandbox.
    var nested: [String] = []
    /// Made up for each run, so that nobody can have written settings for it.
    var profile = "dn" + UUID().uuidString.filter { $0 != "-" }.lowercased()

    /// Each of these acts outside the sandbox, runs the user's own programs, or starts more agents.
    private static let off = ["apps", "plugins", "computer_use", "browser_use", "browser_use_external", "browser_use_full_cdp_access",
                              "goals", "hooks", "memories", "multi_agent", "multi_agent_v2", "image_generation",
                              "skill_mcp_dependency_install", "tool_suggest", "standalone_web_search"]
    /// Without a folder there is nothing to read, and the web is open: no way to touch files at all.
    private static let fileTools = ["shell_tool", "unified_exec", "view_image"]

    /// `usesWeb` is the task without a folder. `folder` is then the empty scratch folder.
    func arguments(folder: URL, usesWeb: Bool, mayEdit: Bool) -> [String] {
        // Settings that would run something later stay read only.
        let kept = (Self.settingsFolders + nested).map { "\(Self.quoted($0))=\"read\"" }.joined(separator: ",")
        let workspace = mayEdit && !usesWeb
            ? #"{"."="write","# + kept + "}"
            : #"{"."="read"}"#
        var paths: [String] = []
        var files = [#"":root"="deny""#, #"":minimal"="read""#, #"":tmpdir"="deny""#, #"":slash_tmp"="deny""#]
        // A path that came twice would make the whole table unreadable.
        for (path, access) in denied.map({ ($0, "deny") }) + readable.map({ ($0, "read") }) where !paths.contains(path) {
            paths.append(path)
            files.append("\(Self.quoted(path))=\"\(access)\"")
        }
        files.append(#"":workspace_roots"="# + workspace)

        var settings = [
            #"approval_policy="never""#,
            #"default_permissions="\#(profile)""#,
            "permissions.\(profile).filesystem={\(files.joined(separator: ","))}",
            "permissions.\(profile).network.enabled=false",
            Self.distrust(folder),
            "notify=[]",
        ]
        settings += mcpServers.map { "mcp_servers.\($0).enabled=false" }
        settings.append(usesWeb ? #"web_search="live""# : #"web_search="disabled""#)

        // Versions too old for `--no-subagents` or `--no-daemon` refuse to start, which is what they should do.
        return ["--no-daemon"] + (usesWeb ? ["--search"] : [])
            + ["exec", "--json", "--skip-git-repo-check", "-C", folder.path, "--ignore-rules", "--no-subagents", "--ephemeral"]
            + settings.flatMap { ["--config", $0] }
            + Self.disabled(Self.off + (usesWeb ? Self.fileTools : []))
            + ["-"]
    }

    /// Asks Codex which MCP servers a run in this folder would load. It has to see the same settings as the run,
    /// or it could name a server that the run does not know, which Codex refuses to start with.
    static func listing(folder: URL) -> [String] {
        ["mcp", "list", "--json", "--config", distrust(folder)] + disabled(off)
    }

    /// Only the names are read. The rest can hold environment values, which are none of our business.
    /// Nil when the list cannot be read or a name cannot be written into a setting.
    static func serverNames(in data: Data) -> [String]? {
        struct Server: Decodable { let name: String }
        guard let names = try? JSONDecoder().decode([Server].self, from: data).map(\.name) else { return nil }
        return names.allSatisfy { $0.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil } ? names : nil
    }

    private static let settingsFolders = [".git", ".codex", ".agents", ".claude"]

    /// Finds the settings of projects below the folder. Codex takes no patterns here, so each one is named.
    /// Nil when there is too much to look through, or a path that cannot be written into the profile.
    static func nestedSettings(in folder: URL, limit: Int = 300_000) -> [String]? {
        let root = AgentTools.realPath(folder.path)
        guard !root.contains("\""), let walk = FileManager.default.enumerator(atPath: root) else { return nil }
        var found: [String] = [], seen = 0
        while let path = walk.nextObject() as? String {
            seen += 1
            guard seen <= limit else { return nil }
            guard settingsFolders.contains((path as NSString).lastPathComponent) else { continue }
            // Also a file: that is what .git is in a worktree or submodule. Skipping there would skip its neighbours.
            if walk.fileAttributes?[.type] as? FileAttributeType == .typeDirectory { walk.skipDescendants() }
            guard path.contains("/") else { continue }
            guard !path.contains("\""), found.count < 200 else { return nil }
            found.append(path)
        }
        return found.sorted()
    }

    /// The part of the disk that is Codex's own program: a release of the standalone installer, the npm packages
    /// its script starts the real binary from, or else just the one file.
    static func programRoot(of program: String) -> String {
        let parts = program.split(separator: "/", omittingEmptySubsequences: false)
        if let index = parts.firstIndex(of: "releases"), index > 0, parts[index - 1] == "standalone", parts.count > index + 1 {
            return parts[...(index + 1)].joined(separator: "/")
        }
        if let index = parts.firstIndex(of: "@openai"), index > 0, parts[index - 1] == "node_modules" {
            return parts[...index].joined(separator: "/")
        }
        return program
    }

    /// A folder's own .codex/config.toml can add MCP servers and more. Codex reads it only in trusted folders,
    /// and trust higher up counts too, so the folder and everything above it is marked untrusted.
    private static func distrust(_ folder: URL) -> String {
        var paths: [String] = []
        for start in [folder.path, AgentTools.realPath(folder.path)] {
            var path = start
            while !path.isEmpty {
                if !paths.contains(path) { paths.append(path) }
                if path == "/" { break }
                path = (path as NSString).deletingLastPathComponent
            }
        }
        return "projects={" + paths.map { quoted($0) + #"={trust_level="untrusted"}"# }.joined(separator: ",") + "}"
    }

    private static func disabled(_ features: [String]) -> [String] { features.flatMap { ["--disable", $0] } }

    /// A TOML string. JSON's escapes are a subset of TOML's once slashes are left alone.
    private static func quoted(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: text, options: [.fragmentsAllowed, .withoutEscapingSlashes])
        return data.map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }
}
