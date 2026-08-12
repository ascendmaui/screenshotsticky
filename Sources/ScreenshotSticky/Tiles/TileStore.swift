import AppKit
import Foundation

@MainActor
final class TileStore: ObservableObject {
    static let shared = TileStore()

    @Published private(set) var items: [CaptureItem] = []

    private init() {}

    func addScreenshot(url: URL) {
        var item = CaptureItem(kind: .screenshot, fileURL: url)
        item.thumbnail = ThumbnailFactory.thumbnail(for: item)
        items.insert(item, at: 0)
        NotificationCenter.default.post(name: .captureItemAdded, object: item)
        layoutNeedsUpdate()
    }

    func addVideo(url: URL) {
        var item = CaptureItem(kind: .video, fileURL: url)
        item.thumbnail = ThumbnailFactory.thumbnail(for: item)
        items.insert(item, at: 0)
        NotificationCenter.default.post(name: .captureItemAdded, object: item)
        layoutNeedsUpdate()
    }

    func remove(_ item: CaptureItem) {
        items.removeAll { $0.id == item.id }
        layoutNeedsUpdate()
    }

    func removeAll() {
        items.removeAll()
        layoutNeedsUpdate()
    }

    func replaceFile(for item: CaptureItem, with url: URL) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        let updated = items[idx]
        // Keep same id/kind, new file + thumb
        let newItem = CaptureItem(
            id: updated.id,
            kind: updated.kind,
            fileURL: url,
            createdAt: updated.createdAt,
            thumbnail: nil
        )
        var withThumb = newItem
        withThumb.thumbnail = ThumbnailFactory.thumbnail(for: newItem)
        items[idx] = withThumb
        layoutNeedsUpdate()
    }

    private func layoutNeedsUpdate() {
        NotificationCenter.default.post(name: .tilesDidChange, object: nil)
    }
}

extension Notification.Name {
    static let tilesDidChange = Notification.Name("ScreenshotSticky.tilesDidChange")
}
