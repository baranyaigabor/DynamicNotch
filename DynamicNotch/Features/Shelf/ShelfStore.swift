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

    func removeAll() { items.forEach(remove) }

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
enum FileDrop {
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            let data: Data? = await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(for: .fileURL) { @Sendable data, _ in continuation.resume(returning: data) }
            }
            if let data, let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL { urls.append(url) }
        }
        return urls
    }
}

@MainActor
final class QuickLookController: NSObject, @preconcurrency QLPreviewPanelDataSource {
    static let shared = QuickLookController()
    private var url: URL?

    func toggle(_ url: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible, self.url == url { panel.orderOut(nil); return }
        self.url = url
        NSApp.activate()
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url as NSURL? }
}
