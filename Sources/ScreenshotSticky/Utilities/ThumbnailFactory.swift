import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum ThumbnailFactory {
    static func imageThumbnail(from url: URL, maxSize: CGFloat = 280) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return NSImage(contentsOf: url)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSize * 2,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return NSImage(contentsOf: url)
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func videoThumbnail(from url: URL, maxSize: CGFloat = 280) -> NSImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxSize * 2, height: maxSize * 2)
        let time = CMTime(seconds: 0.1, preferredTimescale: 600)
        do {
            let cg = try generator.copyCGImage(at: time, actualTime: nil)
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        } catch {
            return nil
        }
    }

    static func thumbnail(for item: CaptureItem) -> NSImage? {
        switch item.kind {
        case .screenshot:
            return imageThumbnail(from: item.fileURL)
        case .video:
            return videoThumbnail(from: item.fileURL)
        }
    }
}
