import Foundation

/// Tasks as JSON that only the user can read, because prompts and answers can be private.
struct AgentStore: Sendable {
    let url: URL

    static var standard: AgentStore {
        AgentStore(url: URL.applicationSupportDirectory.appending(path: "DynamicNotch/AgentTasks.json"))
    }

    /// Held while one copy of the app looks after the store. The system lets go of it when the app ends, however it ends.
    final class Lock {
        private let descriptor: Int32
        fileprivate init(_ descriptor: Int32) { self.descriptor = descriptor }
        deinit { close(descriptor) }
    }

    /// Nil when another copy holds it. Throws when the data folder cannot be written.
    func lock() throws -> Lock? {
        prepareFolder()
        let descriptor = open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 { return Lock(descriptor) }
        let code = errno
        close(descriptor)
        if code == EWOULDBLOCK { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }

    func load() -> [AgentTask] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        if let data = try? Data(contentsOf: url), let tasks = try? JSONDecoder().decode([AgentTask].self, from: data) { return tasks }
        // Kept for inspection, out of the way of the next save.
        let name = "\(url.deletingPathExtension().lastPathComponent).corrupt-\(Int(Date.now.timeIntervalSince1970)).json"
        try? FileManager.default.moveItem(at: url, to: url.deletingLastPathComponent().appending(path: name))
        return []
    }

    @discardableResult
    func save(_ tasks: [AgentTask]) -> Bool {
        let files = FileManager.default
        prepareFolder()
        guard let data = try? JSONEncoder().encode(tasks) else { return false }
        // Written next to the target with the right permissions from the start, then swapped in.
        let draft = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).new")
        try? files.removeItem(at: draft)
        if files.createFile(atPath: draft.path, contents: data, attributes: [.posixPermissions: 0o600]),
           rename(draft.path, url.path) == 0 { return true }
        try? files.removeItem(at: draft)
        return false
    }

    private func prepareFolder() {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }
}
