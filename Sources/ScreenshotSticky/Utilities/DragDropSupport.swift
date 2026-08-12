import AppKit
import SwiftUI
import UniformTypeIdentifiers
import AVFoundation
import CoreImage

// MARK: - Drag out (tiles → other apps / editors)

/// Reliable file drag for macOS floating panels (SwiftUI onDrag is flaky across apps).
struct FileDragSource: NSViewRepresentable {
    let fileURL: URL
    let kind: CaptureKind
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    func makeNSView(context: Context) -> DragSourceView {
        let v = DragSourceView()
        v.fileURL = fileURL
        v.kind = kind
        v.onClick = onClick
        v.onDoubleClick = onDoubleClick
        return v
    }

    func updateNSView(_ nsView: DragSourceView, context: Context) {
        nsView.fileURL = fileURL
        nsView.kind = kind
        nsView.onClick = onClick
        nsView.onDoubleClick = onDoubleClick
    }
}

final class DragSourceView: NSView, NSDraggingSource {
    var fileURL: URL?
    var kind: CaptureKind = .screenshot
    var onClick: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    private var mouseDownPoint: NSPoint?
    private var didDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didDrag = false
        if event.clickCount == 2 {
            onDoubleClick?()
            mouseDownPoint = nil
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        let dist = hypot(p.x - start.x, p.y - start.y)
        guard dist > 4, let url = fileURL else { return }
        didDrag = true
        mouseDownPoint = nil
        beginDrag(url: url, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag, mouseDownPoint != nil, event.clickCount == 1 {
            onClick?()
        }
        mouseDownPoint = nil
        didDrag = false
    }

    private func beginDrag(url: URL, event: NSEvent) {
        // NSURL is NSPasteboardWriting — most reliable for Finder / Slack / Studio drops
        var writers: [NSPasteboardWriting] = [url as NSURL]
        if kind == .screenshot, let img = NSImage(contentsOf: url) {
            writers.append(img)
        }

        let items: [NSDraggingItem] = writers.enumerated().map { index, writer in
            let item = NSDraggingItem(pasteboardWriter: writer)
            if index == 0 {
                let preview: NSImage
                if let img = NSImage(contentsOf: url) {
                    let size = NSSize(width: 120, height: 80)
                    preview = NSImage(size: size, flipped: false) { rect in
                        NSColor.white.setFill()
                        rect.fill()
                        img.draw(in: rect.insetBy(dx: 2, dy: 2), from: .zero, operation: .copy, fraction: 1)
                        NSColor.black.setStroke()
                        NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6).stroke()
                        return true
                    }
                } else {
                    preview = NSImage(size: NSSize(width: 96, height: 64))
                }
                item.setDraggingFrame(NSRect(origin: .zero, size: preview.size), contents: preview)
            }
            return item
        }

        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : [.copy, .move, .generic]
    }
}

// MARK: - Drop helpers

enum DropImport {
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for p in providers {
            if let url = await loadFileURL(p) {
                out.append(url)
            }
        }
        return out
    }

    static func loadFileURL(_ provider: NSItemProvider) async -> URL? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return await withCheckedContinuation { cont in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        cont.resume(returning: url)
                    } else if let url = item as? URL {
                        cont.resume(returning: url)
                    } else {
                        cont.resume(returning: nil)
                    }
                }
            }
        }
        // Image data dropped without URL
        for type in [UTType.png, .jpeg, .tiff, .heic] {
            if provider.hasItemConformingToTypeIdentifier(type.identifier) {
                return await withCheckedContinuation { cont in
                    provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                        guard let data else {
                            cont.resume(returning: nil)
                            return
                        }
                        let url = FileManager.default.temporaryDirectory
                            .appendingPathComponent("drop-\(UUID().uuidString).\(type.preferredFilenameExtension ?? "png")")
                        try? data.write(to: url)
                        cont.resume(returning: url)
                    }
                }
            }
        }
        return nil
    }

    static var mediaTypes: [UTType] {
        [.fileURL, .png, .jpeg, .tiff, .heic, .movie, .mpeg4Movie, .quickTimeMovie, .video, .audio, .mpeg4Audio]
    }

    static func isImage(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "tif", "tiff", "heic", "gif", "webp", "bmp"].contains(e)
    }

    static func isVideo(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "avi", "mkv"].contains(e)
    }

    static func isAudio(_ url: URL) -> Bool {
        let e = url.pathExtension.lowercased()
        return ["m4a", "mp3", "wav", "aac", "caf", "aiff"].contains(e)
    }
}

// MARK: - Still image → video clip (for stitching screenshots into Video Studio)

enum StillClipFactory {
    /// Renders a still image as a short H.264 clip so it can sit on the timeline.
    static func makeVideo(from imageURL: URL, durationSeconds: Double = 3.0) async throws -> URL {
        guard let image = NSImage(contentsOf: imageURL),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CaptureError.captureFailed
        }
        let w = max(2, cg.width & ~1)
        let h = max(2, cg.height & ~1)
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("still-\(UUID().uuidString).mp4")
        if FileManager.default.fileExists(atPath: out.path) {
            try? FileManager.default.removeItem(at: out)
        }

        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        // Scale image into pixel buffer
        var px: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, w, h, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &px)
        guard let buffer = px else { throw CaptureError.encodeFailed }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) {
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])

        let fps: Int32 = 30
        let frameCount = max(1, Int(durationSeconds * Double(fps)))
        for i in 0..<frameCount {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 2_000_000)
            }
            let t = CMTime(value: CMTimeValue(i), timescale: fps)
            adaptor.append(buffer, withPresentationTime: t)
        }
        input.markAsFinished()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            writer.finishWriting { c.resume() }
        }
        guard writer.status == .completed else {
            throw writer.error ?? CaptureError.encodeFailed
        }
        return out
    }
}
