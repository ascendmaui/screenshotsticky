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
    private var isDraggingSession = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Transparent views default mouseDownCanMoveWindow=true, which steals
        // the gesture for window move when the panel is movable by background.
        // Force hit-testing and event ownership for file drag-out.
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Critical: keep tile drags from moving the floating sticky window.
    override var mouseDownCanMoveWindow: Bool { false }

    /// Non-activating panel still needs first-click to reach this view.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Transparent overlay: still claim hits inside bounds so SwiftUI
        // siblings / window-background move don't win the mouse.
        guard !isHidden, alphaValue > 0.01 else { return nil }
        return bounds.contains(point) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        // Stop window-background movement from competing with our gesture.
        window?.disableCursorRects()
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        didDrag = false
        isDraggingSession = false
        if event.clickCount >= 2 {
            onDoubleClick?()
            mouseDownPoint = nil
            return
        }
        // Track until dragged or released (works even if window is not key).
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isDraggingSession else { return }
        guard let start = mouseDownPoint else { return }
        let p = convert(event.locationInWindow, from: nil)
        let dist = hypot(p.x - start.x, p.y - start.y)
        guard dist > 3, let url = fileURL else { return }
        // Prevent re-entrant drag sessions from further mouseDragged events
        didDrag = true
        isDraggingSession = true
        mouseDownPoint = nil
        beginDrag(url: url, event: event)
    }

    override func mouseUp(with event: NSEvent) {
        if !didDrag, mouseDownPoint != nil, event.clickCount == 1 {
            onClick?()
        }
        mouseDownPoint = nil
        didDrag = false
        isDraggingSession = false
        window?.enableCursorRects()
    }

    private func beginDrag(url: URL, event: NSEvent) {
        // File must exist; NSURL alone is the most reliable writer for Finder / Slack / Studio
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        // One item only. Extra items without a valid non-zero draggingFrame crash on
        // macOS 26 in -[NSDraggingItem setDraggingFrame:] during beginDraggingSession.
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)

        let previewSize = NSSize(width: 120, height: 80)
        let loc = convert(event.locationInWindow, from: nil)
        // Frame must be non-empty or AppKit aborts (SIGABRT)
        var frame = NSRect(
            x: loc.x - previewSize.width / 2,
            y: loc.y - previewSize.height / 2,
            width: max(1, previewSize.width),
            height: max(1, previewSize.height)
        )
        if !frame.width.isFinite || !frame.height.isFinite || frame.isNull || frame.isInfinite {
            frame = NSRect(x: 0, y: 0, width: previewSize.width, height: previewSize.height)
        }

        let preview = makeDragPreview(url: url, size: previewSize)
        item.setDraggingFrame(frame, contents: preview)

        beginDraggingSession(with: [item], event: event, source: self)
    }

    private func makeDragPreview(url: URL, size: NSSize) -> NSImage {
        let safe = NSSize(width: max(1, size.width), height: max(1, size.height))
        if kind == .screenshot, let img = NSImage(contentsOf: url), img.size.width > 0, img.size.height > 0 {
            let preview = NSImage(size: safe, flipped: false) { rect in
                NSColor.windowBackgroundColor.setFill()
                rect.fill()
                let inset = rect.insetBy(dx: 2, dy: 2)
                img.draw(in: inset, from: .zero, operation: .copy, fraction: 1)
                NSColor.separatorColor.setStroke()
                let path = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
                path.lineWidth = 1
                path.stroke()
                return true
            }
            if preview.size.width >= 1, preview.size.height >= 1 {
                return preview
            }
        }
        // Video / fallback: solid icon-like tile (never zero-size)
        let fallback = NSImage(size: safe, flipped: false) { rect in
            NSColor.controlAccentColor.withAlphaComponent(0.85).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
            let symbol = NSImage(systemSymbolName: "film", accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
            if let symbol {
                let s = NSSize(width: 28, height: 28)
                let r = NSRect(
                    x: rect.midX - s.width / 2,
                    y: rect.midY - s.height / 2,
                    width: s.width,
                    height: s.height
                )
                symbol.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
        return fallback
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy] : [.copy, .move, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDraggingSession = false
        didDrag = false
        mouseDownPoint = nil
        window?.enableCursorRects()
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
