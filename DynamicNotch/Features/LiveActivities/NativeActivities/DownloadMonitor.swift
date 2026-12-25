import Foundation

/// Watches ~/Downloads for unfinished files. Browsers that publish `Progress`
/// for the file also provide a percentage.
@MainActor
final class DownloadMonitor {
    var onChange: ((Activity?) -> Void)?
    private var source: DispatchSourceFileSystemObject?
    private var subscriptions: [String: Any] = [:]
    private var observations: [String: NSKeyValueObservation] = [:]
    private var fractions: [String: Double] = [:]
    private var active: [String: Date] = [:]

    nonisolated static let partialExtensions: Set<String> = ["download", "crdownload", "part", "opdownload"]

    private var folder: URL? { FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first }

    func start() {
        guard source == nil, let folder else { return }
        let descriptor = open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.scan() } }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
        scan()
    }

    func stop() {
        source?.cancel()
        source = nil
        active.keys.forEach(end)
        onChange?(nil)
    }

    nonisolated static func partialFiles(in names: [String]) -> Set<String> {
        Set(names.filter { partialExtensions.contains(($0 as NSString).pathExtension.lowercased()) })
    }

    private func scan() {
        guard let folder else { return }
        let found = Self.partialFiles(in: (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        for name in active.keys where !found.contains(name) { end(name) }
        for name in found where active[name] == nil { begin(name, in: folder) }
        publish()
    }

    private func begin(_ name: String, in folder: URL) {
        active[name] = .now
        let partial = folder.appending(path: name)
        // Safari publishes on the .download bundle, Chromium on the final name.
        for url in [partial, partial.deletingPathExtension()] {
            subscriptions[url.lastPathComponent] = Progress.addSubscriber(forFileURL: url) { @Sendable [weak self] progress in
                let observation = progress.observe(\.fractionCompleted, options: .initial) { @Sendable [weak self] progress, _ in
                    let fraction = progress.fractionCompleted
                    DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.update(name, fraction) } }
                }
                let box = ObservationBox(observation)
                DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.keep(box.value, for: name) } }
                return nil
            }
        }
    }

    private func keep(_ observation: NSKeyValueObservation, for name: String) {
        if active[name] == nil { observation.invalidate() } else { observations[name] = observation }
    }

    private func end(_ name: String) {
        active[name] = nil
        fractions[name] = nil
        observations.removeValue(forKey: name)?.invalidate()
        for key in [name, (name as NSString).deletingPathExtension] {
            if let token = subscriptions.removeValue(forKey: key) { Progress.removeSubscriber(token) }
        }
    }

    /// Whole percents only, so a fast download cannot flood the UI.
    private func update(_ name: String, _ fraction: Double) {
        guard active[name] != nil else { return }
        let rounded = (fraction * 100).rounded() / 100
        guard fractions[name] != rounded else { return }
        fractions[name] = rounded
        publish()
    }

    private func publish() {
        guard let newest = active.max(by: { $0.value < $1.value }) else { onChange?(nil); return }
        let title = active.count > 1 ? "\(active.count) files" : (newest.key as NSString).deletingPathExtension
        onChange?(Activity(kind: .download, title: title, startedAt: newest.value, progress: fractions[newest.key]))
    }
}

private struct ObservationBox: @unchecked Sendable {
    let value: NSKeyValueObservation
    init(_ value: NSKeyValueObservation) { self.value = value }
}
