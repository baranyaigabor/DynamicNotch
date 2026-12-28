import AppKit
import QuickLookThumbnailing
import QuickLookUI
import UniformTypeIdentifiers

struct ShelfItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let bookmark: Data
    var thumbnail: NSImage?
    var name: String { url.lastPathComponent }

    static func == (a: ShelfItem, b: ShelfItem) -> Bool { a.id == b.id && a.url == b.url && a.thumbnail === b.thumbnail }
}

/// References to dropped files. Only bookmarks are stored, never file contents.
@MainActor @Observable
final class ShelfStore {
    private(set) var items: [ShelfItem] = []
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "shelfBookmarks"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        items = (defaults.array(forKey: Self.key) as? [Data] ?? []).compactMap(Self.resolve)
        // Files deleted since the last launch are gone from the list as well.
        if items.count != defaults.array(forKey: Self.key)?.count ?? 0 { persist() }
    }

    func add(_ urls: [URL]) {
        for url in urls where url.isFileURL && !items.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            guard let bookmark = Self.bookmark(url) else { continue }
            items.append(ShelfItem(id: UUID(), url: url, bookmark: bookmark))
        }
        persist()
        loadThumbnails()
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        item.url.stopAccessingSecurityScopedResource()
        persist()
    }

    func remove(_ files: [ShelfItem]) { files.forEach(remove) }

    func loadThumbnails() {
        for item in items where item.thumbnail == nil {
            let request = QLThumbnailGenerator.Request(fileAt: item.url, size: CGSize(width: 56, height: 56), scale: 2,
                                                       representationTypes: .all)
            Task {
                guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
                      let index = items.firstIndex(where: { $0.id == item.id }) else { return }
                items[index].thumbnail = result.nsImage
            }
        }
    }

    /// Called when the shelf closes.
    func releaseThumbnails() {
        for index in items.indices { items[index].thumbnail = nil }
    }

    private func persist() { defaults.set(items.map(\.bookmark), forKey: Self.key) }

    private static func bookmark(_ url: URL) -> Data? {
        (try? url.bookmarkData(options: .withSecurityScope)) ?? (try? url.bookmarkData())
    }

    private static func resolve(_ data: Data) -> ShelfItem? {
        var stale = false
        let url = (try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale))
            ?? (try? URL(resolvingBookmarkData: data, options: .withoutUI, bookmarkDataIsStale: &stale))
        guard let url else { return nil }
        _ = url.startAccessingSecurityScopedResource()
        guard FileManager.default.fileExists(atPath: url.path) else {
            url.stopAccessingSecurityScopedResource()
            return nil
        }
        return ShelfItem(id: UUID(), url: url, bookmark: stale ? bookmark(url) ?? data : data)
    }
}

@MainActor
final class QuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = QuickLookController()
    private var url: URL?
    private var screen: NSScreen?
    private var observer: (any NSObjectProtocol)?
    private var placing: Task<Void, Never>?
    private var isMoving = false

    func toggle(_ url: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, self.url == url { panel.orderOut(nil); return }
        self.url = url
        screen = PopupScreen.clicked
        NSApp.activate()
        panel.dataSource = self
        panel.reloadData()
        keepInPlace(panel)
        PopupScreen.move(panel, to: screen)
        panel.makeKeyAndOrderFront(nil)
    }

    /// Quick Look goes to the display of the active app when it opens and again when the file has loaded.
    /// Both come with a new size. After that the panel is the user's to move.
    private func keepInPlace(_ panel: NSPanel) {
        placing?.cancel()
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: panel, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.bringBack() }
            }
        }
        placing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, let observer = self.observer else { return }
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    /// While it opens it stays where it is for 0.2 seconds, whatever its frame says.
    /// So it is out of sight for a moment and moved again after that.
    private func bringBack() {
        guard !isMoving, let panel = QLPreviewPanel.shared(), let screen, NSScreen.containing(CGPoint(x: panel.frame.midX, y: panel.frame.midY)) != screen else { return }
        isMoving = true
        panel.alphaValue = 0
        PopupScreen.move(panel, to: screen)
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            PopupScreen.move(panel, to: screen)
            panel.alphaValue = 1
            isMoving = false
        }
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url as NSURL? }
}
