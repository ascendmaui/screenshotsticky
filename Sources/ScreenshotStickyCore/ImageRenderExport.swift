import AppKit
import Foundation
import CoreGraphics

/// Pure-ish image bake + PNG export used by Image Studio (callable from tests).
public enum ImageRenderExport {
    public struct StrokeAnnotation: Equatable, Sendable {
        public enum Kind: String, Sendable {
            case pen, highlight, line, arrow, rect, ellipse, text, number
        }

        public var kind: Kind
        public var points: [CGPoint]
        public var color: NSColor
        public var lineWidth: CGFloat
        public var text: String
        public var fontSize: CGFloat
        public var number: Int
        public var showBox: Bool
        public var boxFill: NSColor

        public init(
            kind: Kind,
            points: [CGPoint],
            color: NSColor = .systemRed,
            lineWidth: CGFloat = 3,
            text: String = "",
            fontSize: CGFloat = 22,
            number: Int = 1,
            showBox: Bool = false,
            boxFill: NSColor = NSColor.black.withAlphaComponent(0.7)
        ) {
            self.kind = kind
            self.points = points
            self.color = color
            self.lineWidth = lineWidth
            self.text = text
            self.fontSize = fontSize
            self.number = number
            self.showBox = showBox
            self.boxFill = boxFill
        }
    }

    /// Map a canvas-space crop rect into image pixel coordinates (flipped Y).
    public static func imageCropRect(
        canvasCrop: CGRect,
        canvasSize: CGSize,
        imageSize: CGSize
    ) -> CGRect? {
        guard canvasSize.width > 0, canvasSize.height > 0,
              imageSize.width > 0, imageSize.height > 0 else { return nil }
        let crop = canvasCrop.standardized
        guard crop.width >= 1, crop.height >= 1 else { return nil }
        let scaleX = imageSize.width / canvasSize.width
        let scaleY = imageSize.height / canvasSize.height
        return CGRect(
            x: crop.minX * scaleX,
            y: (canvasSize.height - crop.maxY) * scaleY,
            width: crop.width * scaleX,
            height: crop.height * scaleY
        )
    }

    /// Crop an image using canvas-space crop rect.
    public static func crop(
        image: NSImage,
        canvasCrop: CGRect,
        canvasSize: CGSize
    ) -> NSImage? {
        guard let imgCrop = imageCropRect(
            canvasCrop: canvasCrop,
            canvasSize: canvasSize,
            imageSize: image.size
        ) else { return nil }
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let px = CGFloat(cg.width) / max(image.size.width, 1)
        let py = CGFloat(cg.height) / max(image.size.height, 1)
        let pixelRect = CGRect(
            x: imgCrop.origin.x * px,
            y: imgCrop.origin.y * py,
            width: imgCrop.width * px,
            height: imgCrop.height * py
        ).integral
        guard pixelRect.width >= 1, pixelRect.height >= 1,
              let cropped = cg.cropping(to: pixelRect) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    /// Composite base image + annotations into a final bitmap (image pixel space).
    public static func render(
        baseImage: NSImage,
        annotations: [StrokeAnnotation],
        canvasSize: CGSize
    ) -> NSImage {
        let size = baseImage.size
        let image = NSImage(size: size)
        image.lockFocus()
        baseImage.draw(in: NSRect(origin: .zero, size: size))

        let scaleX = canvasSize.width > 0 ? size.width / canvasSize.width : 1
        let scaleY = canvasSize.height > 0 ? size.height / canvasSize.height : 1
        let avg = (scaleX + scaleY) / 2
        let canvasH = canvasSize.height > 0 ? canvasSize.height : size.height

        for ann in annotations {
            draw(ann, scaleX: scaleX, scaleY: scaleY, avg: avg, canvasH: canvasH)
        }
        image.unlockFocus()
        return image
    }

    /// Write PNG to disk. Returns false on failure.
    @discardableResult
    public static func writePNG(_ image: NSImage, to url: URL) throws -> Bool {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: url, options: .atomic)
        return true
    }

    /// Create a solid-color bitmap image with a real CGImage (tests / demos).
    public static func makeSolidImage(size: NSSize, color: NSColor) -> NSImage {
        let w = max(1, Int(size.width.rounded()))
        let h = max(1, Int(size.height.rounded()))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            let fallback = NSImage(size: size)
            fallback.lockFocus()
            color.setFill()
            NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
            fallback.unlockFocus()
            return fallback
        }
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        guard let cg = ctx.makeImage() else {
            return NSImage(size: size)
        }
        return NSImage(cgImage: cg, size: NSSize(width: w, height: h))
    }

    private static func draw(
        _ ann: StrokeAnnotation,
        scaleX: CGFloat,
        scaleY: CGFloat,
        avg: CGFloat,
        canvasH: CGFloat
    ) {
        let map = { (p: CGPoint) -> CGPoint in
            CGPoint(x: p.x * scaleX, y: (canvasH - p.y) * scaleY)
        }
        ann.color.setStroke()
        ann.color.setFill()

        switch ann.kind {
        case .pen, .highlight:
            let path = NSBezierPath()
            let pts = ann.points.map(map)
            guard let first = pts.first else { return }
            path.move(to: first)
            for p in pts.dropFirst() { path.line(to: p) }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            if ann.kind == .highlight {
                ann.color.withAlphaComponent(0.35).setStroke()
                path.lineWidth = ann.lineWidth * 3 * avg
            } else {
                path.lineWidth = ann.lineWidth * avg
            }
            path.stroke()
        case .line, .arrow:
            guard let a = ann.points.first, let b = ann.points.last else { return }
            let start = map(a), end = map(b)
            let path = NSBezierPath()
            path.move(to: start)
            path.line(to: end)
            path.lineWidth = ann.lineWidth * avg
            path.lineCapStyle = .round
            path.stroke()
            if ann.kind == .arrow {
                let angle = atan2(end.y - start.y, end.x - start.x)
                let head: CGFloat = 12 + ann.lineWidth
                let p1 = CGPoint(x: end.x - head * cos(angle - .pi / 6), y: end.y - head * sin(angle - .pi / 6))
                let p2 = CGPoint(x: end.x - head * cos(angle + .pi / 6), y: end.y - head * sin(angle + .pi / 6))
                let headPath = NSBezierPath()
                headPath.move(to: end)
                headPath.line(to: p1)
                headPath.line(to: p2)
                headPath.close()
                headPath.fill()
            }
        case .rect, .ellipse:
            guard let a = ann.points.first, let b = ann.points.last else { return }
            let r = CGRect(
                x: min(a.x, b.x) * scaleX,
                y: (canvasH - max(a.y, b.y)) * scaleY,
                width: abs(b.x - a.x) * scaleX,
                height: abs(b.y - a.y) * scaleY
            )
            let path = ann.kind == .rect ? NSBezierPath(rect: r) : NSBezierPath(ovalIn: r)
            path.lineWidth = ann.lineWidth * avg
            path.stroke()
        case .text:
            guard let p = ann.points.first else { return }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: ann.fontSize * avg, weight: .semibold),
                .foregroundColor: ann.color
            ]
            let str = ann.text as NSString
            let textSize = str.size(withAttributes: attrs)
            let pt = CGPoint(x: p.x * scaleX, y: (canvasH - p.y) * scaleY - ann.fontSize * avg)
            if ann.showBox {
                let pad: CGFloat = 8 * avg
                let bubble = CGRect(
                    x: pt.x - pad,
                    y: pt.y - pad / 2,
                    width: textSize.width + pad * 2,
                    height: textSize.height + pad
                )
                ann.boxFill.setFill()
                NSBezierPath(roundedRect: bubble, xRadius: 6 * avg, yRadius: 6 * avg).fill()
            }
            str.draw(at: pt, withAttributes: attrs)
        case .number:
            guard let p = ann.points.first else { return }
            let r: CGFloat = 14 * avg
            let center = CGPoint(x: p.x * scaleX, y: (canvasH - p.y) * scaleY)
            let circle = NSBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ann.color.setFill()
            circle.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 14 * avg),
                .foregroundColor: NSColor.white
            ]
            let s = "\(ann.number)" as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2), withAttributes: attrs)
        }
    }
}
