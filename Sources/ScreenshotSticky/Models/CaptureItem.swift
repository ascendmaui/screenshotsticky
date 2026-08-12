import Foundation
import AppKit

enum CaptureKind: String, Codable, CaseIterable {
    case screenshot
    case video
}

struct CaptureItem: Identifiable, Equatable {
    let id: UUID
    let kind: CaptureKind
    let fileURL: URL
    let createdAt: Date
    var thumbnail: NSImage?

    init(id: UUID = UUID(), kind: CaptureKind, fileURL: URL, createdAt: Date = Date(), thumbnail: NSImage? = nil) {
        self.id = id
        self.kind = kind
        self.fileURL = fileURL
        self.createdAt = createdAt
        self.thumbnail = thumbnail
    }

    var displayName: String {
        fileURL.lastPathComponent
    }

    static func == (lhs: CaptureItem, rhs: CaptureItem) -> Bool {
        lhs.id == rhs.id
    }
}
