import Foundation

struct AgentInvocation: Sendable {
    var executable: URL
    var arguments: [String]
    var environment: [String: String]
    var directory: URL
    var input = Data()
    /// Off for status checks: what they print names the account and is none of our business.
    var capturesOutput = true
    var timeLimit: Duration
    var outputLimit = 1 << 20
    var killGrace: Duration = .seconds(3)
}

struct AgentRunOutput: Equatable, Sendable {
    /// The exit code, or 128 plus the signal that ended it.
    var status: Int32
    var stdout = Data()
    var stderr = Data()
    var timedOut = false
    var overflowed = false
}

/// One child in a session of its own. Both pipes are drained while it runs. When it ends, what is left of its session
/// is killed, also jobs in process groups of their own. Only a job that starts yet another session can outlive a run
/// that ends by itself.
final class AgentProcess: @unchecked Sendable {
    /// Everything below `queue` is only touched on it, apart from `init`.
    private let queue = DispatchQueue(label: "com.dynamicnotch.agent")
    private let done = DispatchGroup()
    private let pid: pid_t
    private let outputLimit: Int
    private let killGrace: Duration

    private var result = AgentRunOutput(status: -1)
    private var readers: [Int32: DispatchSourceRead] = [:]
    private var writer: DispatchSourceWrite?
    private var exitSource: DispatchSourceProcess?
    private var deadline: DispatchWorkItem?
    private var pending: Data
    private var descendants: [pid_t] = []
    private var exited = false
    private var stopping = false
    private var finished = false

    init(_ invocation: AgentInvocation) throws {
        outputLimit = invocation.outputLimit
        killGrace = invocation.killGrace
        pending = invocation.input

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer {
            posix_spawn_file_actions_destroy(&actions)
            posix_spawnattr_destroy(&attributes)
        }

        var input: [Int32] = [-1, -1], output: [Int32] = [-1, -1], errors: [Int32] = [-1, -1]
        var started = false
        // The child's ends are closed here either way; ours only when nothing was started.
        defer {
            for fd in [input[0], output[1], errors[1]] where fd >= 0 { close(fd) }
            if !started { for fd in [input[1], output[0], errors[0]] where fd >= 0 { close(fd) } }
        }
        try Self.open(&input)
        posix_spawn_file_actions_adddup2(&actions, input[0], 0)
        if invocation.capturesOutput {
            try Self.open(&output)
            try Self.open(&errors)
            posix_spawn_file_actions_adddup2(&actions, output[1], 1)
            posix_spawn_file_actions_adddup2(&actions, errors[1], 2)
        } else {
            posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
            posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        }
        posix_spawn_file_actions_addchdir_np(&actions, invocation.directory.path)

        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        // A new session is also a new process group with the child's number.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

        let arguments = ([invocation.executable.path] + invocation.arguments).map { strdup($0) } + [nil]
        let environment = invocation.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (arguments + environment).forEach { free($0) } }
        var child: pid_t = 0
        let code = posix_spawn(&child, invocation.executable.path, &actions, &attributes, arguments, environment)
        guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        pid = child
        started = true

        done.enter()
        let (inputEnd, outputEnd, errorEnd, limit) = (input[1], output[0], errors[0], invocation.timeLimit)
        queue.sync { watch(input: inputEnd, output: outputEnd, errors: errorEnd, timeLimit: limit) }
    }

    func output() async -> AgentRunOutput {
        await withCheckedContinuation { continuation in
            done.notify(queue: queue) { continuation.resume(returning: self.result) }
        }
    }

    /// SIGTERM to the whole group, then SIGKILL for whatever is still there.
    func terminate() {
        queue.async { self.signalStop() }
    }

    /// Waits until the children are gone. Used when the app quits, where nothing asynchronous would run.
    static func shutDown(_ processes: [AgentProcess]) {
        processes.forEach { $0.terminate() }
        let patience = DispatchTime.now() + .seconds(1)
        for process in processes where process.done.wait(timeout: patience) == .timedOut {
            process.queue.async { process.forceKill() }
        }
        let last = DispatchTime.now() + .seconds(2)
        for process in processes { _ = process.done.wait(timeout: last) }
    }

    private static func open(_ ends: inout [Int32]) throws {
        guard pipe(&ends) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EMFILE) }
        ends.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
    }

    private func watch(input: Int32, output: Int32, errors: Int32, timeLimit: Duration) {
        _ = fcntl(input, F_SETFL, O_NONBLOCK)
        // A tool that exits without reading its prompt must not take the app down with SIGPIPE.
        _ = fcntl(input, F_SETNOSIGPIPE, 1)
        let writer = DispatchSource.makeWriteSource(fileDescriptor: input, queue: queue)
        writer.setEventHandler { self.feed(input) }
        writer.setCancelHandler { close(input) }
        writer.activate()
        self.writer = writer

        for (fd, isError) in [(output, false), (errors, true)] where fd >= 0 {
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            let reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            reader.setEventHandler { self.drain(fd, isError: isError) }
            reader.setCancelHandler { close(fd) }
            reader.activate()
            readers[fd] = reader
        }

        let exitSource = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        exitSource.setEventHandler { self.reap(isExiting: true) }
        exitSource.activate()
        self.exitSource = exitSource
        // It may have ended before anyone was watching.
        queue.async { self.reap() }

        // Weak, or a finished run and its output would stay in memory until the time limit passes.
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, !self.exited else { return }
            self.result.timedOut = true
            self.signalStop()
        }
        queue.asyncAfter(deadline: .now() + timeLimit.seconds, execute: deadline)
        self.deadline = deadline
    }

    private func feed(_ fd: Int32) {
        while !pending.isEmpty {
            let written = pending.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if written > 0 {
                pending.removeFirst(written)
                continue
            }
            if errno == EINTR { continue }
            if errno == EAGAIN { return }
            break
        }
        closeInput()
    }

    private func closeInput() {
        writer?.cancel()
        writer = nil
        pending = Data()
    }

    private func drain(_ fd: Int32, isError: Bool) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while readers[fd] != nil {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                append(buffer[0..<count], isError: isError)
            } else if count < 0, errno == EINTR {
                continue
            } else if count < 0, errno == EAGAIN {
                return
            } else {
                readers.removeValue(forKey: fd)?.cancel()
                if exited, readers.isEmpty { finish() }
            }
        }
    }

    private func append(_ bytes: ArraySlice<UInt8>, isError: Bool) {
        if isError {
            // Only the end explains a failure.
            result.stderr.append(contentsOf: bytes)
            if result.stderr.count > 65_536 { result.stderr = Data(result.stderr.suffix(65_536)) }
        } else if result.stdout.count + bytes.count <= outputLimit {
            result.stdout.append(contentsOf: bytes)
        } else if !result.overflowed {
            result.overflowed = true
            forceKill()
        }
    }

    private func signalStop() {
        guard !exited, !stopping else { return }
        stopping = true
        // Some tools put their own children into new groups, out of reach of the group signal.
        descendants = Self.descendants(of: pid)
        kill(-pid, SIGTERM)
        descendants.forEach { _ = kill($0, SIGTERM) }
        queue.asyncAfter(deadline: .now() + killGrace.seconds) { self.forceKill() }
    }

    private func forceKill() {
        guard !exited else { return }
        if !stopping { descendants = Self.descendants(of: pid) }
        kill(-pid, SIGKILL)
        descendants.forEach { _ = kill($0, SIGKILL) }
    }

    /// The exit event can come a moment before the child can be collected, and it comes only once. So then it is waited for.
    private func reap(isExiting: Bool = false) {
        guard !exited else { return }
        var info = siginfo_t(), code: Int32 = 0
        repeat { code = waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT | (isExiting ? 0 : WNOHANG)) } while code < 0 && errno == EINTR
        guard code == 0, info.si_pid == pid else { return }
        // Before the child is collected its group and session number cannot be reused.
        kill(-pid, SIGKILL)
        (descendants + Self.members(ofSession: pid)).forEach { _ = kill($0, SIGKILL) }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
        let signal = status & 0o177
        result.status = signal == 0 ? (status >> 8) & 0xFF : 128 + signal
        exited = true
        deadline?.cancel()
        exitSource?.cancel()
        closeInput()
        if readers.isEmpty { return finish() }
        // Something that escaped the group may hold a pipe open for good.
        queue.asyncAfter(deadline: .now() + 1) { self.finish() }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        readers.values.forEach { $0.cancel() }
        readers = [:]
        // The handlers hold on to this object until they are let go.
        deadline = nil
        exitSource = nil
        done.leave()
    }

    private static func members(ofSession session: pid_t) -> [pid_t] {
        var all = [pid_t](repeating: 0, count: Int(max(proc_listallpids(nil, 0), 0)) + 64)
        let count = proc_listallpids(&all, Int32(all.count * MemoryLayout<pid_t>.stride))
        return all.prefix(Int(max(count, 0))).filter { $0 > 0 && getsid($0) == session }
    }

    private static func descendants(of parent: pid_t) -> [pid_t] {
        var children = [pid_t](repeating: 0, count: 256)
        proc_listchildpids(parent, &children, Int32(children.count * MemoryLayout<pid_t>.stride))
        return children.filter { $0 > 0 }.flatMap { [$0] + descendants(of: $0) }
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
