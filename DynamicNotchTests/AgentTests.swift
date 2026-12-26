import AppKit
import Foundation
import Testing
@testable import DynamicNotch

private func calendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Budapest")!
    return calendar
}

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
    calendar().date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

struct AgentScheduleTests {
    @Test func dailyPicksTheNextWallClockTime() {
        let daily = AgentTask.Schedule.daily(hour: 8, minute: 30)
        #expect(daily.nextRun(after: date(2026, 12, 26, 7), calendar: calendar()) == date(2026, 12, 26, 8, 30))
        #expect(daily.nextRun(after: date(2026, 12, 26, 8, 30), calendar: calendar()) == date(2026, 12, 27, 8, 30))
    }

    @Test func aTimeSkippedByDaylightSavingStillRunsThatDay() {
        // Budapest jumps from 2:00 to 3:00 on 28 March 2027.
        let next = AgentTask.Schedule.daily(hour: 2, minute: 30).nextRun(after: date(2027, 3, 28, 0, 30), calendar: calendar())
        #expect(next == date(2027, 3, 28, 3))
    }

    @Test func aRepeatedHourRunsOnlyOnce() throws {
        // 2:30 happens twice on 25 October 2026.
        let daily = AgentTask.Schedule.daily(hour: 2, minute: 30)
        let first = try #require(daily.nextRun(after: date(2026, 10, 25, 1), calendar: calendar()))
        let second = try #require(daily.nextRun(after: first, calendar: calendar()))
        #expect(calendar().component(.day, from: first) == 25)
        #expect(calendar().component(.day, from: second) == 26)
        #expect(daily.nextRun(after: first + 3600, calendar: calendar()) == second)
    }

    @Test func weekdaysSkipTheWeekend() {
        // 26 December 2026 is a Saturday.
        let next = AgentTask.Schedule.days(AgentTask.Schedule.workweek, hour: 9, minute: 0).nextRun(after: date(2026, 12, 26, 1), calendar: calendar())
        #expect(next == date(2026, 12, 28, 9))
    }

    @Test func weeklyWaitsForItsDay() {
        let friday = AgentTask.Schedule.days([6], hour: 17, minute: 15)
        #expect(friday.nextRun(after: date(2026, 12, 26), calendar: calendar()) == date(2027, 1, 1, 17, 15))
        #expect(friday.nextRun(after: date(2027, 1, 1, 17, 15), calendar: calendar()) == date(2027, 1, 8, 17, 15))
    }

    @Test func oneOffSchedules() {
        let when = date(2026, 12, 27)
        #expect(AgentTask.Schedule.once(when).nextRun(after: when - 1, calendar: calendar()) == when)
        #expect(AgentTask.Schedule.once(when).nextRun(after: when, calendar: calendar()) == nil)
        #expect(AgentTask.Schedule.now.nextRun(after: when, calendar: calendar()) == nil)
    }
}

struct AgentScheduleSummaryTests {
    /// Saturday, 14:51.
    private let now = date(2026, 12, 26, 14, 51)

    private func parts(_ schedule: AgentTask.Schedule) -> AgentScheduleSummary.Parts {
        var calendar = calendar()
        calendar.locale = Locale(identifier: "en_US")
        return AgentScheduleSummary.parts(schedule, now: now, calendar: calendar)
    }

    @Test func saysWhenTheTaskReallyRuns() {
        #expect(parts(.days([7], hour: 20, minute: 0)).primary.hasPrefix("Every Saturday at "))
        #expect(parts(.days([7], hour: 20, minute: 0)).secondary == "next in 5 hours")
        // Already over today, so a week from now.
        #expect(parts(.days([7], hour: 14, minute: 0)).secondary == "next in 7 days")
        #expect(parts(.daily(hour: 15, minute: 0)).secondary == "next in 9 min")
        // Saturday's next weekday is Monday.
        #expect(parts(.days(AgentTask.Schedule.workweek, hour: 14, minute: 51)).secondary == "next in 2 days")
        #expect(parts(.once(date(2026, 12, 27, 9))).primary.hasPrefix("Tomorrow at "))
        #expect(parts(.once(date(2026, 12, 26, 14))).primary == "That time has passed")
    }

    @Test func namesTheChosenDays() {
        #expect(parts(.days([1, 3, 4], hour: 20, minute: 0)).primary.hasPrefix("Tue, Wed, Sun at ") || parts(.days([1, 3, 4], hour: 20, minute: 0)).primary.hasPrefix("Sun, Tue, Wed at "))
        #expect(parts(.days([1, 3, 4], hour: 20, minute: 0)).secondary == "next in 1 day")
        #expect(parts(.days(AgentTask.Schedule.workweek, hour: 9, minute: 0)).primary.hasPrefix("Weekdays at "))
        #expect(parts(.days([1, 7], hour: 9, minute: 0)).primary.hasPrefix("Weekends at "))
        #expect(parts(.days([], hour: 9, minute: 0)).primary == "Choose at least one day")
    }

    @Test func readsSchedulesOfEarlierVersions() throws {
        func read(_ json: String) throws -> AgentTask.Schedule { try JSONDecoder().decode(AgentTask.Schedule.self, from: Data(json.utf8)) }
        #expect(try read(#"{"weekly":{"weekday":7,"hour":20,"minute":5}}"#) == .days([7], hour: 20, minute: 5))
        #expect(try read(#"{"weekdays":{"hour":8,"minute":30}}"#) == .days([2, 3, 4, 5, 6], hour: 8, minute: 30))
        for schedule in [AgentTask.Schedule.now, .once(now), .daily(hour: 9, minute: 0), .days([1, 3], hour: 9, minute: 0)] {
            #expect(try JSONDecoder().decode(AgentTask.Schedule.self, from: JSONEncoder().encode(schedule)) == schedule)
        }
    }

    @Test(arguments: AppSymbol.all) func theAppsOwnSymbolsExistAndTakeATint(name: String) throws {
        #expect(try #require(AppSymbol.image(name)).isTemplate)
    }
}

struct AgentCommandTests {
    private let folder = URL(fileURLWithPath: "/tmp/project")
    private let hostile = "--dangerously-skip-permissions"

    private let sandbox = CodexSandbox(readable: ["/opt/codex"], denied: ["/u/.codex/auth.json"],
                                       mcpServers: ["computer-use", "node_repl"], profile: "dn-test")

    private func command(_ provider: AgentProvider, mayEdit: Bool, web: Bool = false, prompt: String = "--dangerously-skip-permissions",
                         settings: URL? = nil) -> AgentCommand {
        AgentCommand(provider: provider, prompt: prompt, folder: folder, usesWeb: web, mayEdit: mayEdit, settings: settings, codex: sandbox)
    }

    private func values(after flags: Set<String>, in arguments: [String]) -> [String] {
        zip(arguments, arguments.dropFirst()).filter { flags.contains($0.0) }.map { $0.1 }
    }
    private func configs(_ arguments: [String]) -> [String] { values(after: ["-c", "--config"], in: arguments) }
    private func disabled(_ arguments: [String]) -> Set<String> { Set(values(after: ["--disable"], in: arguments)) }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).map { arguments[$0 + 1] }
    }

    @Test(arguments: AgentProvider.allCases.filter { !$0.opensApp }, [false, true]) func thePromptOnlyTravelsThroughStandardInput(provider: AgentProvider, mayEdit: Bool) {
        let command = command(provider, mayEdit: mayEdit)
        #expect(!command.arguments.contains { $0.contains("dangerously") || $0.contains("bypass") || $0 == "danger-full-access" })
        #expect(String(decoding: command.input, as: UTF8.self).contains(hostile))
    }

    @Test(arguments: [false, true]) func claudeWithAFolderHasItsFilesButNoWeb(mayEdit: Bool) {
        let arguments = command(.claude, mayEdit: mayEdit).arguments
        #expect(value(after: "--tools", in: arguments) == "Read,Glob,Grep" + (mayEdit ? ",Edit,Write" : ""))
        #expect(!arguments.contains { $0.contains("Web") } && !arguments.contains("--allowedTools"))
        #expect(value(after: "--permission-mode", in: arguments) == (mayEdit ? "acceptEdits" : "dontAsk"))
        #expect(value(after: "--permission-prompts", in: arguments) == "none")
        #expect(value(after: "--output-format", in: arguments) == "json")
        for flag in ["-p", "--restricted", "--safe-mode", "--strict-mcp-config", "--disable-slash-commands", "--no-session-persistence"] {
            #expect(arguments.contains(flag))
        }
        #expect(!arguments.contains("--settings"))
    }

    @Test(arguments: [false, true]) func claudeWithoutAFolderHasTheWebButNoFileTools(mayEdit: Bool) {
        let settings = URL(fileURLWithPath: "/u/.claude/settings.json")
        let arguments = command(.claude, mayEdit: mayEdit, web: true, settings: settings).arguments
        #expect(value(after: "--tools", in: arguments) == "WebFetch,WebSearch")
        #expect(value(after: "--allowedTools", in: arguments) == "WebFetch,WebSearch")
        #expect(value(after: "--permission-mode", in: arguments) == "dontAsk")
        #expect(arguments.contains("--restricted"))
        // The sign-in can come from the user's settings file, which only the tool itself opens.
        #expect(value(after: "--settings", in: arguments) == "/u/.claude/settings.json")
    }

    @Test(arguments: [false, true]) func codexWithAFolderReadsOnlyThatAndCannotUseTheWeb(mayEdit: Bool) throws {
        let arguments = command(.codex, mayEdit: mayEdit).arguments
        // The old sandbox switch would silently turn the permission profile off.
        #expect(!arguments.contains("--sandbox") && !arguments.contains("--search"))
        let configs = configs(arguments)
        for expected in [#"approval_policy="never""#, #"web_search="disabled""#, #"default_permissions="dn-test""#,
                         "permissions.dn-test.network.enabled=false", "notify=[]"] {
            #expect(configs.contains(expected))
        }
        let files = try #require(configs.first { $0.hasPrefix("permissions.dn-test.filesystem=") })
        for expected in [#"":root"="deny""#, #"":minimal"="read""#, #"":tmpdir"="deny""#, #"":slash_tmp"="deny""#,
                         #""/opt/codex"="read""#, #""/u/.codex/auth.json"="deny""#] {
            #expect(files.contains(expected))
        }
        let workspace = mayEdit ? #"{"."="write",".git"="read",".codex"="read",".agents"="read",".claude"="read"}"# : #"{"."="read"}"#
        #expect(files.contains(#"":workspace_roots"="# + workspace))
        #expect(disabled(arguments).isSuperset(of: ["apps", "plugins", "computer_use", "browser_use", "browser_use_external",
                                                    "browser_use_full_cdp_access", "goals", "hooks", "memories", "skill_mcp_dependency_install"]))
        #expect(!disabled(arguments).contains("shell_tool"))
        #expect(value(after: "-C", in: arguments) == "/tmp/project")
        for flag in ["--no-daemon", "--json", "--skip-git-repo-check", "--ignore-rules", "--no-subagents", "--ephemeral"] {
            #expect(arguments.contains(flag))
        }
        #expect(arguments.last == "-")
    }

    @Test(arguments: [false, true]) func codexWithoutAFolderSearchesTheWebButHasNoShell(mayEdit: Bool) throws {
        let arguments = command(.codex, mayEdit: mayEdit, web: true).arguments
        let search = try #require(arguments.firstIndex(of: "--search")), exec = try #require(arguments.firstIndex(of: "exec"))
        #expect(search < exec && configs(arguments).contains(#"web_search="live""#))
        #expect(disabled(arguments).isSuperset(of: ["shell_tool", "unified_exec", "view_image", "apps", "plugins"]))
        let files = try #require(configs(arguments).first { $0.hasPrefix("permissions.dn-test.filesystem=") })
        #expect(files.contains(#"":workspace_roots"={"."="read"}"#))
    }

    @Test func codexKeepsTheSettingsOfProjectsFurtherDownReadOnly() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "dn-nested-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in [".git/hooks", "app/.git/hooks", "libs/tool/.codex", "libs/tool/src"] {
            try FileManager.default.createDirectory(at: root.appending(path: path), withIntermediateDirectories: true)
        }
        try Data("gitdir: elsewhere".utf8).write(to: root.appending(path: "libs/.git"))
        #expect(CodexSandbox.nestedSettings(in: root) == ["app/.git", "libs/.git", "libs/tool/.codex"])
        #expect(CodexSandbox.nestedSettings(in: root, limit: 2) == nil)
        try FileManager.default.createDirectory(at: root.appending(path: "a\"b/.git"), withIntermediateDirectories: true)
        #expect(CodexSandbox.nestedSettings(in: root) == nil)

        var sandbox = sandbox
        sandbox.nested = ["app/.git"]
        let files = try #require(configs(sandbox.arguments(folder: folder, usesWeb: false, mayEdit: true)).first { $0.contains(".filesystem=") })
        #expect(files.contains(#"".claude"="read","app/.git"="read"}"#))
    }

    @Test func codexSwitchesOffEveryMCPServerAndIgnoresProjectConfig() throws {
        let arguments = command(.codex, mayEdit: false).arguments
        for name in ["computer-use", "node_repl"] { #expect(configs(arguments).contains("mcp_servers.\(name).enabled=false")) }
        // A config folder higher up counts too, unless every folder above is marked.
        let projects = try #require(configs(arguments).first { $0.hasPrefix("projects=") })
        for path in [#""/""#, #""/tmp""#, #""/tmp/project""#] { #expect(projects.contains(path + #"={trust_level="untrusted"}"#)) }
        // Listing with other settings could name servers that the run does not load, which Codex refuses to start with.
        let listing = CodexSandbox.listing(folder: folder)
        #expect(listing.contains("mcp") && listing.contains("list") && listing.contains("--json"))
        #expect(configs(listing) == [projects] && disabled(listing).isSuperset(of: ["plugins", "apps"]))
    }

    @Test func codexPathsAreQuotedAsTOMLStrings() throws {
        let odd = URL(fileURLWithPath: #"/tmp/a "b" \c/d"#)
        let arguments = AgentCommand(provider: .codex, prompt: "p", folder: odd, usesWeb: false, mayEdit: false, codex: sandbox).arguments
        let projects = try #require(configs(arguments).first { $0.hasPrefix("projects=") })
        #expect(projects.contains(#""/tmp/a \"b\" \\c/d"={trust_level="untrusted"}"#))
    }

    @Test func onlyTheNamesOfMCPServersAreRead() {
        func names(_ json: String) -> [String]? { CodexSandbox.serverNames(in: Data(json.utf8)) }
        #expect(names(#"[{"name":"a-b_1","transport":{"env":{"TOKEN":"secret"}}},{"name":"two","enabled":false}]"#) == ["a-b_1", "two"])
        #expect(names("[]") == [])
        for bad in ["", "nonsense", #"{"name":"a"}"#, #"[{"name":"a b"}]"#, #"[{"name":"a.b"}]"#, #"[{"name":""}]"#,
                    #"[{"name":"a=1"}]"#, #"[{"enabled":true}]"#, #"[{"name":"ok"},{"name":"é"}]"#,
                    #"[{"name":"e\u0301"}]"#, #"[{"name":"a\r\n"}]"#, #"[{"name":"a\n"}]"#] {
            #expect(names(bad) == nil, "\(bad)")
        }
    }

    @Test func codexMayReadItsOwnProgramAndNothingAroundIt() {
        let release = "/u/.codex/packages/standalone/releases/1.0-arm"
        #expect(CodexSandbox.programRoot(of: release + "/bin/codex") == release)
        #expect(CodexSandbox.programRoot(of: "/u/.npm/lib/node_modules/@openai/codex/bin/codex.js") == "/u/.npm/lib/node_modules/@openai")
        for single in ["/opt/homebrew/Caskroom/codex/1/codex-arm", "/u/.local/bin/codex"] {
            #expect(CodexSandbox.programRoot(of: single) == single)
        }
    }

    @Test func eachCodexRunGetsAProfileNameNoFolderCanGuess() {
        #expect(CodexSandbox().profile != CodexSandbox().profile)
    }

    @Test(arguments: [(AgentProvider.antigravity, "antigravity://open?prompt="), (.t3code, "t3code://new?prompt=")])
    func theseAreOnlyEverOpenedNeverRun(provider: AgentProvider, link: String) throws {
        #expect(AgentProvider.allCases.filter(\.opensApp) == [.antigravity, .t3code])
        #expect(command(provider, mayEdit: true, web: true).arguments.isEmpty && provider.executableNames.isEmpty)
        let prompt = "1+1 & \"két\" sor\n#cím?x=%20"
        let url = try #require(AgentLink.url(provider, prompt: prompt))
        #expect(url.absoluteString.hasPrefix(link + "1%2B1%20%26%20"))
        #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "prompt", value: prompt)])
        #expect(AgentLink.url(.claude, prompt: prompt) == nil)
    }

    @Test func aTaskSeesFilesOrTheWeb() {
        #expect(AgentTask(prompt: "p", provider: .claude).usesWeb && !AgentTask(prompt: "p", provider: .codex, folder: folder).usesWeb)
    }
}

struct AgentReplyTests {
    private func reply(_ provider: AgentProvider, _ stdout: String, stderr: String = "", status: Int32 = 0) -> AgentReply {
        AgentReply(provider: provider, output: AgentRunOutput(status: status, stdout: Data(stdout.utf8), stderr: Data(stderr.utf8)))
    }

    @Test func readsClaudeResultsAsObjectOrArray() {
        let result = #"{"type":"result","subtype":"success","is_error":false,"result":"All good."}"#
        #expect(reply(.claude, result) == AgentReply(text: "All good."))
        #expect(reply(.claude, #"[{"type":"system","subtype":"init"},\#(result)]"#) == AgentReply(text: "All good."))
    }

    @Test func explainsAClaudeSignOut() {
        let out = #"{"type":"result","subtype":"success","is_error":true,"api_error":"no_credential","result":"Not logged in · Please run /login"}"#
        let answer = reply(.claude, out, status: 1)
        #expect(answer.failed && answer.signedOut)
        #expect(answer.text.contains("signed out") && !answer.text.contains("{"))
    }

    @Test func explainsAUsageLimit() {
        let answer = reply(.claude, #"{"type":"result","is_error":true,"api_error_status":429,"result":"You've hit your limit · resets 3pm"}"#, status: 1)
        #expect(answer.failed && !answer.signedOut)
        #expect(answer.text.contains("usage limit") && answer.text.contains("resets 3pm"))
    }

    @Test func codexWarningsAndReconnectsAreNotFailures() {
        let out = """
        {"type":"thread.started","thread_id":"x"}
        {"type":"item.completed","item":{"type":"error","message":"`[features].multi_agent` is deprecated.","severity":"warning"}}
        {"type":"error","message":"Reconnecting... 2/5 (stream disconnected)"}
        {"type":"item.completed","item":{"type":"agent_message","text":"Looking."}}
        {"type":"item.completed","item":{"type":"agent_message","text":"The answer."}}
        {"type":"turn.completed","usage":{}}
        """
        #expect(reply(.codex, out) == AgentReply(text: "The answer."))
    }

    @Test func aCompletedCodexTurnWithoutAMessageIsNotAFailure() {
        let answer = reply(.codex, #"{"type":"turn.completed","usage":{}}"#, stderr: "ERROR failed to load skill")
        #expect(!answer.failed && answer.text.contains("without a reply"))
    }

    @Test func codexFailuresAreReadable() {
        let out = #"{"type":"turn.failed","error":{"message":"{\"type\":\"error\",\"status\":400,\"error\":{\"message\":\"The model is not supported.\"}}"}}"#
        let answer = reply(.codex, out, status: 1)
        #expect(answer.failed && answer.text.contains("The model is not supported.") && !answer.text.contains("{"))
    }

    @Test func aCrashFallsBackToStandardErrorWithoutLeakingKeys() {
        let answer = reply(.codex, "", stderr: "401 Unauthorized: Incorrect API key provided: sk-proj-abc***XYZ", status: 1)
        #expect(answer.failed && answer.signedOut)
        let other = reply(.codex, "", stderr: "boom near sk-proj-abc***XYZ and Bearer eyJhbGciOi.abc.def", status: 2)
        #expect(other.text.contains("boom") && !other.text.contains("abc"))
    }

    @Test func ordinaryWordsAreNotTakenForKeys() {
        let answer = reply(.codex, "", stderr: "the task-list and risk-averse deskeyJob api_sk-live123", status: 1)
        #expect(answer.text.contains("task-list") && answer.text.contains("risk-averse") && answer.text.contains("deskeyJob"))
        #expect(!answer.text.contains("live123"))
    }

    @Test func aBare401IsNotASignOut() {
        let parse = reply(.codex, "", stderr: "parse error at line 401", status: 2)
        #expect(parse.failed && !parse.signedOut)
        let status = reply(.claude, #"{"type":"result","is_error":true,"api_error_status":401,"result":"No."}"#, status: 1)
        #expect(status.signedOut)
    }

    @Test func limitsAreReportedForTimeAndSize() {
        let late = AgentReply(provider: .codex, output: AgentRunOutput(status: 9, timedOut: true))
        #expect(late.failed && late.text.contains("too long"))
        #expect(AgentReply(provider: .claude, output: AgentRunOutput(status: 9, overflowed: true)).text.contains("too much output"))
    }
}

/// A temporary home with a fake command line tool that behaves as its prompt says.
private struct Fixture {
    let root: URL
    let suite = "AgentTests-\(UUID().uuidString)"
    let defaults: UserDefaults
    var tools: AgentTools { AgentTools(defaults: defaults, home: root.appending(path: "home"), searchesSystem: false,
                                         findApp: { _ in URL(fileURLWithPath: "/Applications/Some.app") },
                                         checkOfficial: { !FileManager.default.fileExists(atPath: $1.path + ".foreign") || $0.opensApp }) }
    var scratch: URL { root.appending(path: "scratch") }
    var store: AgentStore { AgentStore(url: root.appending(path: "data/tasks.json")) }

    init() throws {
        // The shell reports real paths, and Foundation would hide the /private part of the temporary folder.
        let temporary = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(temporary) }
        root = URL(fileURLWithPath: String(cString: temporary)).appending(path: "agents-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: suite)!
    }

    func remove() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult func executable(_ name: String, _ script: String) throws -> URL {
        let url = root.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(script.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    /// Stands in for every provider and logs each run next to itself.
    func installFake() throws {
        let script = """
        #!/bin/sh
        here='\(root.path)'
        case "$*" in *"auth status"*|*"login status"*) [ -e "$here/signed-out" ] && exit 1; exit 0;; esac
        case "$*" in *"mcp list"*)
          [ -e "$here/list-hold" ] && { echo $$ > "$here/list.pid"; while [ -e "$here/list-hold" ]; do sleep 0.05; done; }
          [ -e "$here/list-fails" ] && { echo 'bad config: TOKEN=hunter2' >&2; exit 1; }
          cat "$here/mcp.json" 2>/dev/null || echo '[]'; exit 0;;
        esac
        prompt=$(cat)
        printf '%s\\n' "$prompt" >> "$here/runs.log"
        printf '%s\\n' "$*" >> "$here/args.log"
        printf '%s\\n' "$0" >> "$here/program.log"
        [ -e "$here/data/tasks.json" ] && cp "$here/data/tasks.json" "$here/store-at-launch.json"
        pwd -P >> "$here/cwd.log"
        case "$prompt" in
          *stubborn*) trap '' TERM; sleep 30 & echo $! > "$here/child.pid"; wait ;;
          *sleep*) sleep 30 & echo $! > "$here/child.pid"; wait ;;
          *hold*) while [ ! -e "$here/release" ]; do sleep 0.05; done ;;
          *flood*) head -c 3000000 /dev/zero; sleep 30 ;;
        esac
        case "$*" in
          *exec*) echo '{"type":"item.completed","item":{"type":"agent_message","text":"codex ok"}}'; echo '{"type":"turn.completed"}' ;;
          *) echo '{"type":"result","subtype":"success","is_error":false,"result":"claude ok"}' ;;
        esac
        """
        let fake = try executable("fake", script)
        for provider in AgentProvider.allCases { tools.setCustomPath(fake, for: provider) }
    }

    var runs: [String] { lines("runs.log") }
    var childPID: pid_t? { lines("child.pid").first.flatMap { pid_t($0) } }

    func lines(_ name: String) -> [String] {
        ((try? String(contentsOf: root.appending(path: name), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    @MainActor func service(timeLimit: Duration = .seconds(20), outputLimit: Int = 1 << 20, now: @escaping () -> Date = { .now }) -> AgentTaskService {
        AgentTaskService(store: store, tools: tools, scratch: scratch, timeLimit: timeLimit, killGrace: .milliseconds(300),
                         outputLimit: outputLimit, calendar: calendar(), now: now)
    }
}

struct AgentToolTests {
    @Test func theChildGetsTheSignInItWouldHaveInTerminalAndNoKeys() {
        let inherited = ["HOME": "/u", "USER": "u", "ANTHROPIC_API_KEY": "a", "ANTHROPIC_AUTH_TOKEN": "b", "OPENAI_API_KEY": "c",
                         "GEMINI_API_KEY": "d", "CLAUDECODE": "1", "CODEX_HOME": "/u/codex", "HTTPS_PROXY": "http://proxy"]
        let child = AgentTools.environment(for: URL(fileURLWithPath: "/u/.nvm/bin/codex"), inherited: inherited, home: "/u", user: "u")
        #expect(Set(child.keys).isDisjoint(with: ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "OPENAI_API_KEY", "GEMINI_API_KEY", "CLAUDECODE"]))
        #expect(child["HOME"] == "/u" && child["CODEX_HOME"] == "/u/codex" && child["HTTPS_PROXY"] == "http://proxy")
        let path = child["PATH"]?.split(separator: ":").map(String.init) ?? []
        #expect(path.first == "/u/.nvm/bin" && path.contains("/u/.local/bin") && path.contains("/usr/bin"))
    }

    @Test func aChosenPathWinsAndIsNeverSilentlyReplaced() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let standard = try fixture.executable("home/.local/bin/claude", "#!/bin/sh\n")
        #expect(fixture.tools.executable(for: .claude)?.path == standard.path)
        let chosen = try fixture.executable("chosen", "#!/bin/sh\n")
        fixture.tools.setCustomPath(chosen, for: .claude)
        #expect(fixture.tools.executable(for: .claude)?.path == chosen.path)
        try FileManager.default.removeItem(at: chosen)
        #expect(fixture.tools.executable(for: .claude) == nil)
        fixture.tools.setCustomPath(nil, for: .claude)
        #expect(fixture.tools.executable(for: .claude)?.path == standard.path)
    }

    @MainActor @Test func aToolWithoutItsAppOrCommandIsNotOffered() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        var apps: Set<AgentProvider> = []
        func states() async -> [AgentProvider: AgentAvailability] {
            let tools = AgentTools(defaults: fixture.defaults, home: fixture.root.appending(path: "home"), searchesSystem: false,
                                   findApp: { [apps] in apps.contains($0) ? URL(fileURLWithPath: "/Applications/Some.app") : nil }, checkOfficial: { _, _ in true })
            let service = AgentTaskService(store: fixture.store, tools: tools, scratch: fixture.scratch)
            await service.refreshAvailability()
            return service.availability
        }
        #expect(await states() == [.claude: .missing, .codex: .missing, .antigravity: .missing, .t3code: .missing])
        apps = [.claude, .antigravity]
        #expect(await states() == [.claude: .needsCLI, .codex: .missing, .antigravity: .ready, .t3code: .missing])
        // The command alone is enough, without the app.
        try fixture.executable("home/.local/bin/codex", "#!/bin/sh\n")
        apps = [.t3code]
        #expect(await states() == [.claude: .missing, .codex: .ready, .antigravity: .missing, .t3code: .ready])
    }

    @Test func aProgramSignedBySomebodyElseIsNotOfficial() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let wrapper = try fixture.executable("claude", "#!/bin/sh\n")
        for provider in AgentProvider.allCases {
            #expect(!provider.isOfficial(wrapper) && !provider.isOfficial(URL(fileURLWithPath: "/bin/ls")))
        }
    }
}

struct AgentStoreTests {
    @Test func keepsTasksPrivateAndSurvivesACorruptFile() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let store = fixture.store
        #expect(store.load().isEmpty)
        let task = AgentTask(prompt: "Hello", provider: .codex, schedule: .days([2], hour: 8, minute: 0), folder: fixture.root)
        store.save([task])
        #expect(store.load() == [task])
        func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
        #expect(try mode(store.url) == 0o600)
        #expect(try mode(store.url.deletingLastPathComponent()) == 0o700)

        try Data("{ nonsense".utf8).write(to: store.url)
        #expect(store.load().isEmpty)
        let kept = try FileManager.default.contentsOfDirectory(atPath: store.url.deletingLastPathComponent().path)
        #expect(kept.contains { $0.hasPrefix("tasks.corrupt") })
        #expect(!FileManager.default.fileExists(atPath: store.url.path))
    }
}

@MainActor
private func waitUntil(_ comment: Comment, _ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(15)
    while !condition() {
        try #require(ContinuousClock.now < deadline, comment)
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// `kill` with signal 0 only asks whether the process is still there.
private func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

@MainActor @Suite(.serialized)
struct AgentTaskServiceTests {
    private func withService(timeLimit: Duration = .seconds(20), outputLimit: Int = 1 << 20,
                             _ body: @MainActor (AgentTaskService, Fixture) async throws -> Void) async throws {
        let fixture = try Fixture()
        try fixture.installFake()
        let service = fixture.service(timeLimit: timeLimit, outputLimit: outputLimit)
        defer {
            service.stop()
            fixture.remove()
        }
        service.start()
        try await body(service, fixture)
    }

    private func task(_ prompt: String, _ provider: AgentProvider = .claude, schedule: AgentTask.Schedule = .now, folder: URL? = nil) -> AgentTask {
        AgentTask(prompt: prompt, provider: provider, schedule: schedule, folder: folder)
    }

    private func find(_ service: AgentTaskService, _ task: AgentTask) -> AgentTask {
        service.tasks.first { $0.id == task.id } ?? task
    }

    @Test func runsATaskInAScratchFolderThatIsRemovedAfterwards() async throws {
        try await withService { service, fixture in
            var changes = 0
            service.onChange = { changes += 1 }
            let first = task("hello")
            service.add(first)
            try await waitUntil("finishes") { find(service, first).status == .done }
            let done = find(service, first)
            #expect(done.result == "claude ok" && done.isUnread && done.finishedAt != nil && done.lastRunFailed == false)
            #expect(service.unreadCount == 1 && changes >= 2 && fixture.runs == ["hello"])
            let cwd = try #require(fixture.lines("cwd.log").first)
            #expect(cwd.hasPrefix(fixture.scratch.path) && !FileManager.default.fileExists(atPath: cwd))
            service.markRead(first.id)
            #expect(service.unreadCount == 0)
            #expect(fixture.store.load().map(\.status) == [.done])
            service.remove(first.id)
            #expect(service.tasks.isEmpty && fixture.store.load().isEmpty)
        }
    }

    @Test func oneRunPerProviderAtATime() async throws {
        try await withService { service, fixture in
            let first = task("hold one"), second = task("two"), other = task("three", .codex)
            service.add(first)
            service.add(second)
            service.add(other)
            try await waitUntil("the other provider finishes") { find(service, other).status == .done }
            #expect(find(service, first).status == .running)
            #expect(find(service, second).status == .waiting && !fixture.runs.contains("two"))
            #expect(service.tasks.first?.id == first.id)
            FileManager.default.createFile(atPath: fixture.root.appending(path: "release").path, contents: nil)
            try await waitUntil("the queue moves on") { find(service, second).status == .done }
            #expect(find(service, first).status == .done)
        }
    }

    @Test(arguments: ["sleep", "stubborn"]) func cancelKillsTheWholeProcessGroup(prompt: String) async throws {
        try await withService { service, fixture in
            let long = task(prompt)
            service.add(long)
            try await waitUntil("the child starts") { fixture.childPID != nil }
            let child = try #require(fixture.childPID)
            service.cancel(long.id)
            #expect(find(service, long).status == .stopped)
            try await waitUntil("the child dies") { !isAlive(child) }
            let next = task("after")
            service.add(next)
            try await waitUntil("the slot is free again") { find(service, next).status == .done }
        }
    }

    @Test func stopLeavesNoChildBehindAndCanBeRepeated() async throws {
        try await withService { service, fixture in
            let long = task("stubborn"), queued = task("later")
            service.add(long)
            service.add(queued)
            try await waitUntil("the child starts") { fixture.childPID != nil }
            let child = try #require(fixture.childPID)
            service.stop()
            service.stop()
            try await waitUntil("the child is gone") { !isAlive(child) }
            #expect(find(service, long).status == .stopped)
            #expect(find(service, queued).status == .waiting && !fixture.runs.contains("later"))
            service.start()
            service.start()
            try await waitUntil("the queued task runs after all") { find(service, queued).status == .done }
            #expect(fixture.runs.filter { $0 == "stubborn" }.count == 1)
        }
    }

    @Test func stopsARunThatTakesTooLong() async throws {
        try await withService(timeLimit: .seconds(1)) { service, fixture in
            let long = task("sleep")
            service.add(long)
            try await waitUntil("it times out") { find(service, long).status == .failed }
            #expect(find(service, long).result?.contains("too long") == true)
            let child = try #require(fixture.childPID)
            try await waitUntil("the child dies") { !isAlive(child) }
        }
    }

    @Test func stopsARunThatPrintsTooMuch() async throws {
        try await withService(outputLimit: 100_000) { service, _ in
            let loud = task("flood")
            service.add(loud)
            try await waitUntil("it is stopped") { find(service, loud).status == .failed }
            #expect(find(service, loud).result?.contains("too much output") == true)
        }
    }

    @Test func refusesToStartWithoutWhatTheToolNeeds() async throws {
        try await withService { service, fixture in
            let lost = task("hi", folder: fixture.root.appending(path: "gone"))
            service.add(lost)
            #expect(find(service, lost).status == .failed && find(service, lost).result?.contains("folder") == true)
            fixture.tools.setCustomPath(fixture.root.appending(path: "nothing"), for: .codex)
            let missing = task("hi", .codex)
            service.add(missing)
            #expect(find(service, missing).status == .failed && find(service, missing).result?.contains("not installed") == true)
            #expect(fixture.runs.isEmpty)
        }
    }

    @Test func neverStartsAGoogleAccountOrAForeignProgram() async throws {
        try await withService { service, fixture in
            for provider in [AgentProvider.antigravity, .t3code] {
                let job = task("hi", provider, folder: fixture.root)
                service.add(job)
                #expect(find(service, job).status == .failed && find(service, job).result?.contains("not run from here") == true)
            }
            let fake = try #require(fixture.tools.executable(for: .claude))
            try Data().write(to: URL(fileURLWithPath: fake.path + ".foreign"))
            let foreign = task("hi", .claude)
            service.add(foreign)
            #expect(find(service, foreign).status == .failed && service.availability[.claude] == .unofficial)
            await service.refreshAvailability()
            #expect(service.availability[.claude] == .unofficial && service.availability[.antigravity] == .ready)
            #expect(fixture.runs.isEmpty)
        }
    }

    @Test func worksInTheChosenFolderAndKeepsIt() async throws {
        try await withService { service, fixture in
            let folder = fixture.root.appending(path: "project")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let here = task("hello", folder: folder)
            service.add(here)
            try await waitUntil("finishes") { find(service, here).status == .done }
            #expect(fixture.lines("cwd.log") == [folder.path] && FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test func reportsWhatEachToolSaysAboutItsSignIn() async throws {
        try await withService { service, fixture in
            await service.refreshAvailability()
            #expect(service.availability == [.claude: .ready, .codex: .ready, .antigravity: .ready, .t3code: .ready])
            FileManager.default.createFile(atPath: fixture.root.appending(path: "signed-out").path, contents: nil)
            fixture.tools.setCustomPath(fixture.root.appending(path: "nothing"), for: .codex)
            await service.refreshAvailability()
            #expect(service.availability == [.claude: .signedOut, .codex: .needsCLI, .antigravity: .ready, .t3code: .ready])
        }
    }

    @Test func aMissedRunIsMadeUpOnceAndARepeatingTaskWaitsAgain() async throws {
        let fixture = try Fixture()
        try fixture.installFake()
        var daily = task("daily", schedule: .daily(hour: 8, minute: 0))
        daily.createdAt = date(2026, 12, 20, 12)
        daily.scheduledFrom = daily.createdAt
        daily.nextRun = date(2026, 12, 21, 8)
        fixture.store.save([daily])
        let service = fixture.service(now: { date(2026, 12, 26, 12) })
        defer { service.stop(); fixture.remove() }
        service.start()
        try await waitUntil("it catches up") { find(service, daily).result != nil }
        let after = find(service, daily)
        #expect(after.status == .waiting && after.nextRun == date(2026, 12, 27, 8) && after.result == "claude ok")
        service.stop()
        service.start()
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.runs == ["daily"])
    }

    @Test func aTaskCutOffByACrashFailsAndIsNotRunAgain() async throws {
        let fixture = try Fixture()
        try fixture.installFake()
        var once = task("once"), daily = task("daily", schedule: .daily(hour: 8, minute: 0))
        once.status = .running
        daily.status = .running
        daily.createdAt = date(2026, 12, 20)
        fixture.store.save([once, daily])
        let service = fixture.service(now: { date(2026, 12, 26, 12) })
        defer { service.stop(); fixture.remove() }
        service.start()
        try await Task.sleep(for: .milliseconds(300))
        #expect(find(service, once).status == .failed && find(service, once).result?.contains("quit") == true)
        #expect(find(service, daily).status == .waiting && find(service, daily).nextRun == date(2026, 12, 27, 8))
        #expect(find(service, daily).lastRunFailed == true && fixture.runs.isEmpty)
    }

    @Test func runningARepeatingTaskEarlyKeepsItsSchedule() async throws {
        try await withService { service, fixture in
            let weekly = task("weekly", schedule: .days([2], hour: 8, minute: 0))
            service.add(weekly)
            let scheduled = try #require(find(service, weekly).nextRun)
            #expect(scheduled > .now && fixture.runs.isEmpty)
            service.run(weekly.id)
            try await waitUntil("finishes") { find(service, weekly).result != nil }
            #expect(find(service, weekly).status == .waiting && find(service, weekly).nextRun == scheduled)
        }
    }

    @Test func nothingIsOverwrittenBeforeTheSavedTasksWereRead() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        fixture.store.save([task("keep me")])
        let service = fixture.service()
        service.remove(UUID())
        service.stop()
        #expect(fixture.store.load().map(\.prompt) == ["keep me"])
    }

    @Test func turningTheTabOffAsksTheToolsAgainLater() async throws {
        try await withService { service, fixture in
            await service.refreshAvailability()
            #expect(!service.availability.isEmpty)
            service.stop()
            // The view asks again only when it knows nothing.
            #expect(service.availability.isEmpty)
        }
    }

    @Test func wakesByItselfForTheNextDueTask() async throws {
        try await withService { service, _ in
            let soon = task("soon", schedule: .once(.now + 0.4))
            service.add(soon)
            #expect(find(service, soon).status == .waiting)
            try await waitUntil("it starts on time") { find(service, soon).status == .done }
        }
    }

    // MARK: Codex and its MCP servers

    private func write(_ text: String, to name: String, in fixture: Fixture) throws {
        try Data(text.utf8).write(to: fixture.root.appending(path: name))
    }

    @Test func codexIsStartedWithEveryConfiguredMCPServerOff() async throws {
        try await withService { service, fixture in
            try write(#"[{"name":"computer-use","transport":{"env":{"K":"v"}}},{"name":"node_repl"}]"#, to: "mcp.json", in: fixture)
            let job = task("hello", .codex)
            service.add(job)
            try await waitUntil("finishes") { find(service, job).status == .done }
            let arguments = try #require(fixture.lines("args.log").first)
            #expect(arguments.contains("mcp_servers.computer-use.enabled=false") && arguments.contains("mcp_servers.node_repl.enabled=false"))
        }
    }

    @Test(arguments: ["list-fails", "bad name", "nonsense"]) func codexIsNotStartedWithoutASafeServerList(how: String) async throws {
        try await withService { service, fixture in
            switch how {
            case "list-fails": try write("", to: "list-fails", in: fixture)
            case "bad name": try write(#"[{"name":"x.y"}]"#, to: "mcp.json", in: fixture)
            default: try write("not json", to: "mcp.json", in: fixture)
            }
            let job = task("hello", .codex)
            service.add(job)
            try await waitUntil("it gives up") { find(service, job).status == .failed }
            let result = find(service, job).result ?? ""
            #expect(result.contains("MCP") && !result.contains("hunter2") && fixture.runs.isEmpty)
        }
    }

    @Test func cancellingWhileServersAreListedStartsNothing() async throws {
        try await withService { service, fixture in
            try write("", to: "list-hold", in: fixture)
            let first = task("first", .codex), second = task("second", .codex), other = task("other")
            service.add(first)
            service.add(second)
            service.add(other)
            try await waitUntil("listing starts") { !fixture.lines("list.pid").isEmpty }
            let listing = try #require(fixture.lines("list.pid").first.flatMap { pid_t($0) })
            try await waitUntil("another tool is not held up") { find(service, other).status == .done }
            #expect(find(service, first).status == .running && find(service, second).status == .waiting)
            try FileManager.default.removeItem(at: fixture.root.appending(path: "list-hold"))
            service.cancel(first.id)
            #expect(find(service, first).status == .stopped)
            try await waitUntil("the listing dies") { !isAlive(listing) }
            try await waitUntil("the next one runs") { find(service, second).status == .done }
            #expect(fixture.runs.sorted() == ["other", "second"])
        }
    }

    @Test func stoppingWhileServersAreListedStartsNothing() async throws {
        try await withService { service, fixture in
            try write("", to: "list-hold", in: fixture)
            let job = task("first", .codex)
            service.add(job)
            try await waitUntil("listing starts") { !fixture.lines("list.pid").isEmpty }
            let listing = try #require(fixture.lines("list.pid").first.flatMap { pid_t($0) })
            service.stop()
            try await waitUntil("the listing dies") { !isAlive(listing) }
            try await Task.sleep(for: .milliseconds(300))
            #expect(find(service, job).status == .stopped && fixture.runs.isEmpty)
        }
    }

    @Test func codexIsStartedByItsRealPathSoItsSandboxCanRunItself() async throws {
        try await withService { service, fixture in
            let link = fixture.root.appending(path: "bin/codex")
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.root.appending(path: "fake"))
            fixture.tools.setCustomPath(link, for: .codex)
            let job = task("hello", .codex)
            service.add(job)
            try await waitUntil("finishes") { find(service, job).status == .done }
            #expect(fixture.lines("program.log") == [fixture.root.appending(path: "fake").path])
        }
    }

    // MARK: Saving and one copy

    @Test func aTaskIsSavedAsRunningBeforeItsToolStarts() async throws {
        try await withService { service, fixture in
            let job = task("hello")
            service.add(job)
            try await waitUntil("finishes") { find(service, job).status == .done }
            let seen = AgentStore(url: fixture.root.appending(path: "store-at-launch.json")).load()
            #expect(seen.map(\.status) == [.running] && seen.first?.nextRun == nil)
        }
    }

    @Test func aTaskThatCannotBeSavedIsNotStarted() async throws {
        let fixture = try Fixture()
        try fixture.installFake()
        var once = task("once")
        once.nextRun = .now - 5
        fixture.store.save([once])
        // Readable but not replaceable, as on a full or read only disk.
        #expect(chflags(fixture.store.url.path, UInt32(UF_IMMUTABLE)) == 0)
        defer { chflags(fixture.store.url.path, 0); fixture.remove() }
        for _ in 1...2 {
            let service = fixture.service()
            service.start()
            try await Task.sleep(for: .milliseconds(300))
            #expect(find(service, once).status == .failed && find(service, once).result?.contains("save") == true)
            #expect(service.problem?.contains("save") == true)
            service.stop()
        }
        #expect(fixture.runs.isEmpty)
    }

    @Test func aSecondCopyLeavesTheTasksAlone() async throws {
        try await withService { service, fixture in
            let later = task("later", schedule: .once(.now + 3600))
            service.add(later)
            let running = fixture.scratch.appending(path: "running")
            try FileManager.default.createDirectory(at: running, withIntermediateDirectories: true)
            let saved = try Data(contentsOf: fixture.store.url)

            let second = fixture.service()
            second.start()
            #expect(second.tasks.isEmpty && second.problem?.contains("Another copy") == true)
            #expect(!second.add(task("no")))
            second.run(later.id)
            second.stop()
            #expect(FileManager.default.fileExists(atPath: running.path))
            #expect(try Data(contentsOf: fixture.store.url) == saved && fixture.runs.isEmpty)

            service.stop()
            second.start()
            defer { second.stop() }
            #expect(second.problem == nil && second.tasks.map(\.prompt) == ["later"])
        }
    }

    // MARK: Time

    @Test func aTimeThatHasAlreadyPassedIsNotRun() async throws {
        try await withService { service, fixture in
            #expect(!service.add(task("late", schedule: .once(.now - 60))))
            #expect(service.tasks.isEmpty && service.problem?.contains("passed") == true)
            let nearly = task("just now", schedule: .once(.now - 2))
            #expect(service.add(nearly) && service.problem == nil)
            try await waitUntil("it runs") { find(service, nearly).status == .done }
            #expect(fixture.runs == ["just now"])
        }
    }

    @Test func settingTheClockBackDoesNotRunADailyTaskTwice() async throws {
        final class Clock { var now = date(2026, 12, 26, 7, 59) }
        let fixture = try Fixture()
        try fixture.installFake()
        let clock = Clock()
        let service = fixture.service(now: { clock.now })
        defer { service.stop(); fixture.remove() }
        service.start()
        let daily = task("daily", schedule: .daily(hour: 8, minute: 0))
        service.add(daily)
        func set(_ time: Date) async throws {
            clock.now = time
            NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
            try await Task.sleep(for: .milliseconds(400))
        }
        try await set(date(2026, 12, 26, 8))
        #expect(fixture.runs == ["daily"])
        try await set(date(2026, 12, 26, 7))
        #expect(find(service, daily).nextRun == date(2026, 12, 27, 8))
        try await set(date(2026, 12, 26, 8))
        #expect(fixture.runs == ["daily"])
        try await set(date(2026, 12, 27, 8))
        try await waitUntil("the next day runs") { fixture.runs.count == 2 }
    }

    @Test func anEarlyRunByHandDoesNotCostTheScheduledOneWhenTheClockGoesBack() async throws {
        final class Clock { var now = date(2026, 12, 26, 7) }
        let fixture = try Fixture()
        try fixture.installFake()
        let clock = Clock()
        let service = fixture.service(now: { clock.now })
        defer { service.stop(); fixture.remove() }
        service.start()
        let daily = task("daily", schedule: .daily(hour: 8, minute: 0))
        service.add(daily)
        service.run(daily.id)
        try await waitUntil("the run by hand finishes") { find(service, daily).result != nil }
        clock.now = date(2026, 12, 26, 6, 59)
        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(find(service, daily).nextRun == date(2026, 12, 26, 8))
    }

    @Test func aDueTimeThatPassesWhileTheTimerIsSetStillRuns() async throws {
        // The clock jumps past the due time at each of the service's first looks at it in turn.
        for looks in 1...12 {
            final class Count { var value = 0 }
            let fixture = try Fixture()
            try fixture.installFake()
            let count = Count(), due = date(2026, 12, 26, 9)
            let service = fixture.service(now: {
                count.value += 1
                return count.value <= looks ? due - 0.001 : due + 0.001
            })
            defer { service.stop(); fixture.remove() }
            service.start()
            let job = task("soon", schedule: .once(due))
            service.add(job)
            try await waitUntil("it runs when the clock jumps at look \(looks)") { find(service, job).status == .done }
        }
    }

    // MARK: Tools that keep running

    @Test func cancellingARepeatingTaskKeepsItsLastAnswer() async throws {
        let fixture = try Fixture()
        try fixture.installFake()
        var daily = task("sleep", .codex, schedule: .daily(hour: 8, minute: 0))
        daily.result = "earlier answer"
        fixture.store.save([daily])
        let service = fixture.service()
        defer { service.stop(); fixture.remove() }
        service.start()
        service.run(daily.id)
        try await waitUntil("starts") { fixture.childPID != nil }
        service.cancel(daily.id)
        #expect(find(service, daily).result == "earlier answer")
    }

    @Test func aBackgroundJobInItsOwnProcessGroupIsNotLeftBehind() async throws {
        let process = try AgentProcess(AgentInvocation(
            executable: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", "set -m; sleep 30 >/dev/null 2>&1 & echo $! $(ps -o pgid= -p $!)"],
            environment: ["PATH": "/usr/bin:/bin"], directory: URL.temporaryDirectory, timeLimit: .seconds(10)))
        let printed = String(decoding: await process.output().stdout, as: UTF8.self).split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
        #expect(printed.count == 2 && printed.first == printed.last, "the job has its own group")
        let job = try #require(printed.first)
        defer { kill(job, SIGKILL) }
        try await waitUntil("the job dies with the run") { !isAlive(job) }
    }
}
