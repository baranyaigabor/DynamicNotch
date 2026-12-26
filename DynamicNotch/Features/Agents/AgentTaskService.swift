import AppKit

/// Stores tasks, wakes up for the next due one and runs it with the chosen official tool.
/// One task is one run: nothing is retried, each tool runs one task at a time, and only one copy of the app runs any.
@MainActor @Observable
final class AgentTaskService {
    /// Running first, then upcoming by date, then finished, newest first.
    /// A waiting task whose `nextRun` has passed is in line for its tool.
    private(set) var tasks: [AgentTask] = []
    private(set) var availability: [AgentProvider: AgentAvailability] = [:]
    /// What each tool is started from, and the paths the user chose. For Settings.
    private(set) var executables: [AgentProvider: URL] = [:]
    private(set) var customPaths: [AgentProvider: URL] = [:]
    /// Why the tasks are not being looked after, or what the user should know about their last request.
    private(set) var problem: String?
    @ObservationIgnored var onChange: (() -> Void)?

    var unreadCount: Int { tasks.count(where: \.isUnread) }

    private static let saveProblem = "DynamicNotch could not save your tasks, so nothing is started. Check the free space on this Mac."

    private struct Run {
        let task: AgentTask.ID
        let process: AgentProcess
        let scratch: URL?
        /// Cancelled or removed: the tool stays busy until the process is gone, and its output is ignored.
        var abandoned = false
    }

    @ObservationIgnored private var store: AgentStore?
    @ObservationIgnored private var lock: AgentStore.Lock?
    @ObservationIgnored private let tools: AgentTools
    @ObservationIgnored private let scratch: URL
    @ObservationIgnored private let timeLimit: Duration
    @ObservationIgnored private let killGrace: Duration
    @ObservationIgnored private let outputLimit: Int
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var runs: [AgentProvider: Run] = [:]
    @ObservationIgnored private var probes: [ObjectIdentifier: AgentProcess] = [:]
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var refreshes = 0
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var started = false

    init(store: AgentStore = .standard, tools: AgentTools = AgentTools(),
         scratch: URL = URL.cachesDirectory.appending(path: "DynamicNotch/AgentScratch"),
         timeLimit: Duration = .seconds(15 * 60), killGrace: Duration = .seconds(3), outputLimit: Int = 8 << 20,
         calendar: Calendar = .autoupdatingCurrent, now: @escaping () -> Date = { .now }) {
        self.store = store
        self.tools = tools
        self.scratch = scratch
        self.timeLimit = timeLimit
        self.killGrace = killGrace
        self.outputLimit = outputLimit
        self.calendar = calendar
        self.now = now
    }

    func start() {
        guard !started, acquire() else { return }
        started = true
        problem = nil
        load()
        // Left over from a run that the app did not live to clean up.
        try? FileManager.default.removeItem(at: scratch)
        observeClock()
        reschedule()
    }

    func stop() {
        let processes = runs.values.map(\.process) + probes.values
        if started || !probes.isEmpty {
            // A check that is cut off says nothing, and whatever was known may be old when the tab comes back.
            refreshes += 1
            availability = [:]
        }
        guard started else {
            problem = nil
            return AgentProcess.shutDown(processes)
        }
        started = false
        timer?.cancel()
        observers.forEach { center, token in center.removeObserver(token) }
        observers = []
        for run in runs.values where !run.abandoned {
            guard let index = index(run.task) else { continue }
            settle(index, "Stopped because DynamicNotch quit or the Agents tab was turned off.\(tasks[index].provider.leftover)",
                   status: .stopped, failed: true)
        }
        AgentProcess.shutDown(processes)
        runs.values.forEach { remove(scratch: $0.scratch) }
        runs = [:]
        commit()
        // Another copy may look after the tasks from here on, so they are read again next time.
        if store != nil {
            loaded = false
            lock = nil
        }
        problem = nil
    }

    /// Asks each tool's own status command, where there is one. Costs no model call.
    func refreshAvailability() async {
        #if DEBUG
        // Sample data keeps its made-up states.
        guard store != nil else { return }
        #endif
        refreshes += 1
        let refresh = refreshes
        var pending: [(AgentProvider, AgentProcess)] = []
        for provider in AgentProvider.allCases {
            customPaths[provider] = tools.customPath(for: provider)
            executables[provider] = tools.executable(for: provider)
            if provider.opensApp {
                availability[provider] = tools.app(for: provider) == nil ? .missing : .ready
                continue
            }
            guard let executable = executables[provider] else {
                availability[provider] = tools.app(for: provider) == nil ? .missing : .needsCLI
                continue
            }
            guard tools.isOfficial(executable, for: provider) else {
                availability[provider] = .unofficial
                continue
            }
            guard let probe = statusCheck(provider, executable) else {
                availability[provider] = .ready
                continue
            }
            if availability[provider] != .ready, availability[provider] != .signedOut { availability[provider] = .checking }
            probes[ObjectIdentifier(probe)] = probe
            pending.append((provider, probe))
        }
        for (provider, probe) in pending {
            let output = await probe.output()
            probes[ObjectIdentifier(probe)] = nil
            // A later refresh knows better, for instance after the user chose another binary.
            if refresh == refreshes { availability[provider] = output.status == 1 && !output.timedOut ? .signedOut : .ready }
        }
    }

    func setCustomPath(_ url: URL?, for provider: AgentProvider) {
        tools.setCustomPath(url, for: provider)
        availability[provider] = nil
        Task { await refreshAvailability() }
    }

    /// False when the task was not taken: `problem` then says why, unless there was nothing to do.
    @discardableResult
    func add(_ task: AgentTask) -> Bool {
        guard loaded, !task.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let date = now()
        // Choosing and sending takes a moment, so a time a few seconds ago still means now.
        if case .once(let when) = task.schedule, when < date - 5 {
            problem = "That time has already passed. Choose a later one."
            return false
        }
        problem = nil
        var task = task
        task.createdAt = date
        task.scheduledFrom = date
        task.status = .waiting
        task.startedAt = nil
        task.finishedAt = nil
        task.result = nil
        task.lastRunFailed = nil
        task.isUnread = false
        task.nextRun = switch task.schedule {
        case .now: date
        case .once(let when): when
        case .daily, .weekdays, .weekly: upcoming(task, after: date)
        }
        tasks.append(task)
        advance()
        return true
    }

    /// Runs a task right away, also one that is scheduled for later or already finished.
    func run(_ id: AgentTask.ID) {
        guard let index = index(id), !isRunning(id), !isQueued(tasks[index]) else { return }
        tasks[index].status = .waiting
        tasks[index].nextRun = now()
        tasks[index].isUnread = false
        advance()
    }

    /// Stops a running task. A repeating one keeps its schedule.
    func cancel(_ id: AgentTask.ID) {
        guard let index = index(id) else { return }
        let task = tasks[index]
        if abandon(id) {
            // A repeating task keeps its last answer, unless there is something to warn about.
            let text = task.repeats && task.provider.leftover.isEmpty ? task.result : "Stopped.\(task.provider.leftover)"
            settle(index, text, status: .stopped, failed: false)
            tasks[index].isUnread = false
        } else if task.status == .waiting {
            if !task.repeats {
                tasks[index].status = .stopped
                tasks[index].nextRun = nil
                tasks[index].finishedAt = now()
            } else if isQueued(task) {
                tasks[index].scheduledFrom = now()
                tasks[index].nextRun = upcoming(task, after: now())
            }
        } else {
            return
        }
        advance()
    }

    func remove(_ id: AgentTask.ID) {
        // The task and its result are gone, so this is the only place left to say it.
        if abandon(id), let leftover = tasks.first(where: { $0.id == id })?.provider.leftover, !leftover.isEmpty {
            problem = "The task was removed.\(leftover)"
        }
        tasks.removeAll { $0.id == id }
        advance()
    }

    func markRead(_ id: AgentTask.ID) {
        guard let index = index(id), tasks[index].isUnread else { return }
        tasks[index].isUnread = false
        commit()
    }

    #if DEBUG
    /// Shows made-up tasks and never writes them over the real ones.
    func loadPreview(_ preview: [AgentTask], availability: [AgentProvider: AgentAvailability]) {
        store = nil
        loaded = true
        tasks = preview
        self.availability = availability
    }
    #endif

    // MARK: Running

    private func advance() {
        while started, let index = sorted().first(where: { isQueued($0) && runs[$0.provider] == nil }).flatMap({ self.index($0.id) }) {
            launch(index)
        }
        commit()
    }

    private func launch(_ index: Int) {
        let task = tasks[index], provider = task.provider
        func refuse(_ reason: String) { self.refuse(task.id, reason) }
        if provider.opensApp { return refuse("\(provider.title) tasks are not run from here. Send this one from the Antigravity app.") }
        guard let executable = tools.executable(for: provider) else {
            availability[provider] = tools.app(for: provider) == nil ? .missing : .needsCLI
            return refuse("\(provider.title) is not installed. Choose its location in Settings.")
        }
        guard tools.isOfficial(executable, for: provider) else {
            availability[provider] = .unofficial
            return refuse("\(executable.lastPathComponent) is not the program published by the makers of \(provider.title), so it was not started.")
        }
        var isFolder: ObjCBool = false
        if let folder = task.folder {
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
                return refuse("The folder “\(folder.lastPathComponent)” no longer exists.")
            }
        } else if provider.requiresFolder {
            return refuse("\(provider.title) works inside a project. Choose a folder for this task.")
        }
        // Marked and saved before anything starts, so that a crash or a full disk can never make it run twice.
        tasks[index].status = .running
        tasks[index].startedAt = now()
        tasks[index].scheduledFrom = now()
        tasks[index].finishedAt = nil
        tasks[index].nextRun = nil
        guard save() else {
            tasks[index] = task
            return refuse("It was not started, because DynamicNotch could not save that it ran. Check the free space on this Mac.")
        }
        // Codex's rules only match the real path, not one that leads through a link.
        let chosen = provider == .codex ? task.folder.map { URL(fileURLWithPath: AgentTools.realPath($0.path)) } : task.folder
        let directory = chosen ?? scratch.appending(path: UUID().uuidString)
        let temporary = task.folder == nil ? directory : nil
        do {
            if let temporary {
                try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            guard provider == .codex else { return try start(task, executable, in: directory, scratch: temporary) }
            // Only Codex knows its MCP servers, and they depend on the folder. It is asked first, so each can be switched off.
            let listing = AgentInvocation(
                executable: URL(fileURLWithPath: AgentTools.realPath(executable.path)), arguments: CodexSandbox.listing(folder: directory),
                environment: tools.environment(for: executable), directory: directory,
                timeLimit: min(timeLimit, .seconds(30)), killGrace: killGrace)
            try follow(listing, for: task, scratch: temporary) { service, run, output in
                service.listed(task, run, executable, in: directory, output)
            }
        } catch {
            remove(scratch: temporary)
            refuse("\(provider.title) could not be started: \(error.localizedDescription)")
        }
    }

    private func listed(_ task: AgentTask, _ run: Run, _ executable: URL, in directory: URL, _ output: AgentRunOutput) {
        guard !run.abandoned else { return release(task.provider) }
        guard output.status == 0, !output.timedOut, !output.overflowed, let servers = CodexSandbox.serverNames(in: output.stdout) else {
            refuse(task.id, "Codex could not list its MCP servers in a way that lets each one be switched off, "
                   + "so the task was not started. Run codex mcp list in Terminal to check.")
            return release(task.provider)
        }
        guard task.mayEdit, task.folder != nil else { return launchCodex(task, run, executable, in: directory, servers: servers, nested: []) }
        Task { [weak self] in
            let nested = await Task.detached { CodexSandbox.nestedSettings(in: directory) }.value
            // Stopped or cancelled while looking through the folder.
            guard let self, let current = self.runs[task.provider], current.process === run.process else { return }
            guard !current.abandoned else { return self.release(task.provider) }
            guard let nested else {
                self.refuse(task.id, "The folder is too large, or has a name Codex cannot protect while it may edit. Choose a smaller folder.")
                return self.release(task.provider)
            }
            self.launchCodex(task, current, executable, in: directory, servers: servers, nested: nested)
        }
    }

    private func launchCodex(_ task: AgentTask, _ run: Run, _ executable: URL, in directory: URL, servers: [String], nested: [String]) {
        do {
            try start(task, executable, in: directory, scratch: run.scratch, servers: servers, nested: nested)
        } catch {
            refuse(task.id, "\(task.provider.title) could not be started: \(error.localizedDescription)")
            release(task.provider)
        }
    }

    private func start(_ task: AgentTask, _ executable: URL, in directory: URL, scratch: URL?, servers: [String] = [], nested: [String] = []) throws {
        let provider = task.provider
        // Codex's sandbox starts its own program again, which it cannot do through a link.
        let program = provider == .codex ? AgentTools.realPath(executable.path) : executable.path
        let command = AgentCommand(
            provider: provider, prompt: task.prompt, folder: directory, usesWeb: task.folder == nil, mayEdit: task.mayEdit,
            settings: provider == .claude ? tools.claudeSettings() : nil,
            codex: provider == .codex ? tools.codexSandbox(program: program, servers: servers, nested: nested) : CodexSandbox())
        let invocation = AgentInvocation(
            executable: URL(fileURLWithPath: program), arguments: command.arguments, environment: tools.environment(for: executable),
            directory: directory, input: command.input, timeLimit: timeLimit, outputLimit: outputLimit, killGrace: killGrace)
        try follow(invocation, for: task, scratch: scratch) { service, run, output in service.finished(run, provider, output) }
    }

    /// Starts a process that holds the tool's slot until `then` has dealt with its output.
    private func follow(_ invocation: AgentInvocation, for task: AgentTask, scratch: URL?,
                        then: @escaping @MainActor (AgentTaskService, Run, AgentRunOutput) -> Void) throws {
        let process = try AgentProcess(invocation)
        let provider = task.provider
        runs[provider] = Run(task: task.id, process: process, scratch: scratch)
        Task { [weak self] in
            let output = await process.output()
            // A run that ended with `stop()` is no longer anyone's business.
            guard let self, let run = self.runs[provider], run.process === process else { return }
            then(self, run, output)
        }
    }

    private func finished(_ run: Run, _ provider: AgentProvider, _ output: AgentRunOutput) {
        if !run.abandoned, let index = index(run.task) {
            let reply = AgentReply(provider: provider, output: output)
            if reply.signedOut { availability[provider] = .signedOut } else if !reply.failed { availability[provider] = .ready }
            settle(index, String(reply.text.prefix(50_000)), status: reply.failed ? .failed : .done, failed: reply.failed)
        }
        release(provider)
    }

    /// Frees the tool for the next task.
    private func release(_ provider: AgentProvider) {
        remove(scratch: runs.removeValue(forKey: provider)?.scratch)
        advance()
    }

    /// Ends a task that could not be started.
    private func refuse(_ id: AgentTask.ID, _ reason: String) {
        if let index = index(id) { settle(index, reason, status: .failed, failed: true) }
    }

    /// Records how a run ended. A repeating task goes back to waiting for its next time.
    private func settle(_ index: Int, _ text: String?, status: AgentTask.Status, failed: Bool) {
        let date = now()
        var task = tasks[index]
        task.result = text
        task.finishedAt = date
        task.lastRunFailed = failed
        task.isUnread = true
        task.scheduledFrom = date
        task.status = task.repeats ? .waiting : status
        task.nextRun = task.repeats ? upcoming(task, after: date) : nil
        tasks[index] = task
    }

    /// Stops the process of a task, if it has one.
    private func abandon(_ id: AgentTask.ID) -> Bool {
        guard let entry = runs.first(where: { $0.value.task == id && !$0.value.abandoned }) else { return false }
        runs[entry.key]?.abandoned = true
        entry.value.process.terminate()
        return true
    }

    private func statusCheck(_ provider: AgentProvider, _ executable: URL) -> AgentProcess? {
        let arguments: [String]
        switch provider {
        case .claude: arguments = AgentCommand.claudeIsolation(settings: tools.claudeSettings()) + ["auth", "status"]
        case .codex: arguments = ["login", "status"]
        case .antigravity, .t3code: return nil
        }
        return try? AgentProcess(AgentInvocation(
            executable: executable, arguments: arguments, environment: tools.environment(for: executable),
            directory: URL.temporaryDirectory, capturesOutput: false, timeLimit: .seconds(15), killGrace: killGrace))
    }

    private func remove(scratch folder: URL?) {
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    // MARK: Schedule

    private func observeClock() {
        let system = NotificationCenter.default, workspace = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name)] = [
            (system, .NSSystemClockDidChange), (system, .NSSystemTimeZoneDidChange), (system, .NSCalendarDayChanged),
            (workspace, NSWorkspace.didWakeNotification),
        ]
        observers = events.map { center, name in
            (center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reschedule() }
            })
        }
    }

    /// The next time of a repeating task after `date`.
    private func upcoming(_ task: AgentTask, after date: Date) -> Date? {
        var from = date
        // The last run lies ahead: the clock was set back, and the day it covered must not come round again.
        // More than a week ahead, the clock was simply wrong when it ran.
        if let last = task.startedAt, last > now(), last.timeIntervalSince(now()) < 7 * 86_400,
           let day = calendar.dateInterval(of: .day, for: last),
           let time = task.schedule.nextRun(after: day.start - 1, calendar: calendar), time <= last {
            from = max(date, day.end - 1)
        }
        return task.schedule.nextRun(after: from, calendar: calendar)
    }

    /// Works out the coming times again. One that has already passed stays, and is made up once.
    private func reschedule() {
        let date = now()
        for (index, task) in tasks.enumerated() where task.status == .waiting && task.repeats && (task.nextRun.map { $0 > date } ?? true) {
            tasks[index].nextRun = upcoming(task, after: min(task.scheduledFrom ?? task.createdAt, date))
        }
        advance()
    }

    /// A single sleep until the next task is due. One that fell due since the last look is taken up at once,
    /// and those in line for a busy tool when it is free.
    private func arm() {
        timer?.cancel()
        guard started, let next = tasks.compactMap({ $0.status == .waiting && runs[$0.provider] == nil ? $0.nextRun : nil }).min()
        else { return }
        let wait = max(next.timeIntervalSince(now()), 0.05)
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.advance() }
        }
    }

    // MARK: List

    /// Only one copy of the app may look after the store, or a task would run twice.
    private func acquire() -> Bool {
        guard let store else { return true }
        do {
            if lock == nil { lock = try store.lock() }
            if lock != nil { return true }
            problem = "Another copy of DynamicNotch is looking after your tasks. Quit it, then turn the Agents tab off and on."
        } catch {
            problem = "DynamicNotch cannot write to its data folder, so no task is run. \(error.localizedDescription)"
        }
        return false
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        tasks = store?.load() ?? []
        for (index, task) in tasks.enumerated() where task.status == .running {
            settle(index, "DynamicNotch quit unexpectedly while this task was running, so it may have gone on without it. It was not run again.\(task.provider.leftover)",
                   status: .failed, failed: true)
        }
        tasks = sorted()
    }

    private func commit() {
        tasks = sorted()
        save()
        arm()
        onChange?()
    }

    @discardableResult
    private func save() -> Bool {
        // Before the file was read, the list is empty and must not replace it.
        guard loaded, let store else { return true }
        let saved = store.save(tasks)
        if !saved { problem = Self.saveProblem } else if problem == Self.saveProblem { problem = nil }
        return saved
    }

    private func sorted() -> [AgentTask] {
        func rank(_ task: AgentTask) -> Int { task.status == .running ? 0 : task.status == .waiting ? 1 : 2 }
        return tasks.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            switch rank(a) {
            case 0: return (a.startedAt ?? a.createdAt) < (b.startedAt ?? b.createdAt)
            case 1:
                let first = a.nextRun ?? .distantFuture, second = b.nextRun ?? .distantFuture
                return first != second ? first < second : a.createdAt < b.createdAt
            default: return (a.finishedAt ?? a.createdAt) > (b.finishedAt ?? b.createdAt)
            }
        }
    }

    private func index(_ id: AgentTask.ID) -> Int? { tasks.firstIndex { $0.id == id } }
    private func isRunning(_ id: AgentTask.ID) -> Bool { runs.values.contains { $0.task == id && !$0.abandoned } }
    private func isQueued(_ task: AgentTask) -> Bool { task.status == .waiting && task.nextRun.map { $0 <= now() } == true }
}
