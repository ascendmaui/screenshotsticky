import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum ImageTool: String, CaseIterable, Identifiable {
    case select, crop, text, pen, arrow, rect, highlight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .crop: return "Crop"
        case .text: return "Text"
        case .pen: return "Pen"
        case .arrow: return "Arrow"
        case .rect: return "Rectangle"
        case .highlight: return "Highlight"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .text: return "textformat"
        case .pen: return "pencil.tip"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .highlight: return "highlighter"
        }
    }
}

struct DrawableAnnotation: Identifiable {
    let id = UUID()
    var tool: ImageTool
    var points: [CGPoint]
    var color: Color
    var lineWidth: CGFloat
    var text: String = ""
    var fontSize: CGFloat = 22
}

struct ImageEditorView: View {
    let item: CaptureItem
    var onSave: (URL) -> Void
    var onCancel: () -> Void

    @State private var baseImage: NSImage?
    @State private var tool: ImageTool = .pen
    @State private var color: Color = .red
    @State private var lineWidth: CGFloat = 3
    @State private var annotations: [DrawableAnnotation] = []
    @State private var current: DrawableAnnotation?
    @State private var cropRect: CGRect? = nil
    @State private var isDraggingCrop = false
    @State private var textDraft = "Label"
    @State private var fontSize: CGFloat = 22
    @State private var canvasSize: CGSize = .zero

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            GeometryReader { geo in
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    if let baseImage {
                        CanvasView(
                            image: baseImage,
                            annotations: annotations,
                            current: current,
                            cropRect: cropRect,
                            tool: tool,
                            canvasSize: $canvasSize,
                            onDragStart: handleDragStart,
                            onDrag: handleDrag,
                            onDragEnd: handleDragEnd
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView("Loading…")
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
            Divider()
            bottomBar
        }
        .onAppear {
            baseImage = NSImage(contentsOf: item.fileURL)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            ForEach(ImageTool.allCases) { t in
                Button {
                    tool = t
                } label: {
                    Label(t.title, systemImage: t.systemImage)
                        .labelStyle(.iconOnly)
                        .frame(width: 28, height: 28)
                        .background(tool == t ? Color.accentColor.opacity(0.2) : Color.clear)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(t.title)
            }

            Divider().frame(height: 20)

            ColorPicker("", selection: $color)
                .labelsHidden()
                .frame(width: 28)

            Slider(value: $lineWidth, in: 1...16) { Text("Width") }
                .frame(width: 100)
                .help("Stroke width")

            if tool == .text {
                TextField("Text", text: $textDraft)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 140)
                Slider(value: $fontSize, in: 12...64) { Text("Size") }
                    .frame(width: 90)
            }

            Spacer()

            Button("Undo") {
                if !annotations.isEmpty { annotations.removeLast() }
            }
            .disabled(annotations.isEmpty)

            Button("Clear") {
                annotations.removeAll()
                cropRect = nil
            }

            if tool == .crop, cropRect != nil {
                Button("Apply Crop") { applyCrop() }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var bottomBar: some View {
        HStack {
            Text("Single-click tools draw on the image. Crop: drag a region, then Apply Crop.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Save") { save() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
    }

    private func handleDragStart(at point: CGPoint) {
        switch tool {
        case .crop:
            cropRect = CGRect(origin: point, size: .zero)
            isDraggingCrop = true
        case .text:
            var ann = DrawableAnnotation(tool: .text, points: [point], color: color, lineWidth: lineWidth)
            ann.text = textDraft
            ann.fontSize = fontSize
            annotations.append(ann)
        case .select:
            break
        default:
            current = DrawableAnnotation(tool: tool, points: [point], color: color, lineWidth: lineWidth)
        }
    }

    private func handleDrag(at point: CGPoint) {
        switch tool {
        case .crop:
            guard isDraggingCrop, var r = cropRect else { return }
            r.size = CGSize(width: point.x - r.origin.x, height: point.y - r.origin.y)
            cropRect = r
        case .text, .select:
            break
        default:
            current?.points.append(point)
        }
    }

    private func handleDragEnd(at point: CGPoint) {
        switch tool {
        case .crop:
            isDraggingCrop = false
            if var r = cropRect {
                // Normalize negative size
                if r.width < 0 {
                    r.origin.x += r.width
                    r.size.width = -r.width
                }
                if r.height < 0 {
                    r.origin.y += r.height
                    r.size.height = -r.height
                }
                cropRect = r
            }
        case .text, .select:
            break
        default:
            if let current {
                annotations.append(current)
            }
            current = nil
        }
    }

    private func applyCrop() {
        guard let image = baseImage, let crop = cropRect, canvasSize.width > 0, canvasSize.height > 0 else { return }
        let imgSize = image.size
        let scaleX = imgSize.width / canvasSize.width
        let scaleY = imgSize.height / canvasSize.height
        // SwiftUI canvas Y is top-left; NSImage is bottom-left
        let imgCrop = CGRect(
            x: crop.minX * scaleX,
            y: (canvasSize.height - crop.maxY) * scaleY,
            width: crop.width * scaleX,
            height: crop.height * scaleY
        )
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let pixelScaleX = CGFloat(cg.width) / imgSize.width
        let pixelScaleY = CGFloat(cg.height) / imgSize.height
        let pixelRect = CGRect(
            x: imgCrop.origin.x * pixelScaleX,
            y: imgCrop.origin.y * pixelScaleY,
            width: imgCrop.width * pixelScaleX,
            height: imgCrop.height * pixelScaleY
        ).integral
        guard let cropped = cg.cropping(to: pixelRect) else { return }
        baseImage = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        annotations.removeAll()
        cropRect = nil
        canvasSize = .zero
    }

    private func save() {
        guard let rendered = renderFinalImage() else { return }
        let dir = AppSettings.shared.screenshotDirectory
        let name = ScreenshotCapture.timestampedName(prefix: "Screenshot_edited", ext: "png")
        let url = dir.appendingPathComponent(name)
        if let tiff = rendered.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
            onSave(url)
        }
    }

    private func renderFinalImage() -> NSImage? {
        guard let baseImage else { return nil }
        let size = baseImage.size
        let image = NSImage(size: size)
        image.lockFocus()
        baseImage.draw(in: NSRect(origin: .zero, size: size))

        let scaleX = canvasSize.width > 0 ? size.width / canvasSize.width : 1
        let scaleY = canvasSize.height > 0 ? size.height / canvasSize.height : 1

        for ann in annotations {
            let nsColor = NSColor(ann.color)
            nsColor.setStroke()
            nsColor.setFill()

            switch ann.tool {
            case .pen, .highlight:
                let path = NSBezierPath()
                let pts = ann.points.map { CGPoint(x: $0.x * scaleX, y: (canvasSize.height - $0.y) * scaleY) }
                guard let first = pts.first else { continue }
                path.move(to: first)
                for p in pts.dropFirst() { path.line(to: p) }
                path.lineWidth = ann.lineWidth * ((scaleX + scaleY) / 2)
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                if ann.tool == .highlight {
                    nsColor.withAlphaComponent(0.35).setStroke()
                    path.lineWidth = ann.lineWidth * 3 * ((scaleX + scaleY) / 2)
                }
                path.stroke()
            case .rect:
                guard let a = ann.points.first, let b = ann.points.last else { continue }
                let r = CGRect(
                    x: min(a.x, b.x) * scaleX,
                    y: (canvasSize.height - max(a.y, b.y)) * scaleY,
                    width: abs(b.x - a.x) * scaleX,
                    height: abs(b.y - a.y) * scaleY
                )
                let path = NSBezierPath(rect: r)
                path.lineWidth = ann.lineWidth * ((scaleX + scaleY) / 2)
                path.stroke()
            case .arrow:
                guard let a = ann.points.first, let b = ann.points.last else { continue }
                let start = CGPoint(x: a.x * scaleX, y: (canvasSize.height - a.y) * scaleY)
                let end = CGPoint(x: b.x * scaleX, y: (canvasSize.height - b.y) * scaleY)
                drawArrow(from: start, to: end, width: ann.lineWidth * ((scaleX + scaleY) / 2))
            case .text:
                guard let p = ann.points.first else { continue }
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: ann.fontSize * ((scaleX + scaleY) / 2), weight: .semibold),
                    .foregroundColor: nsColor
                ]
                let pt = CGPoint(x: p.x * scaleX, y: (canvasSize.height - p.y) * scaleY - ann.fontSize)
                (ann.text as NSString).draw(at: pt, withAttributes: attrs)
            default:
                break
            }
        }

        image.unlockFocus()
        return image
    }

    private func drawArrow(from: CGPoint, to: CGPoint, width: CGFloat) {
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        path.lineWidth = width
        path.lineCapStyle = .round
        path.stroke()

        let angle = atan2(to.y - from.y, to.x - from.x)
        let head: CGFloat = 12 + width
        let p1 = CGPoint(x: to.x - head * cos(angle - .pi / 6), y: to.y - head * sin(angle - .pi / 6))
        let p2 = CGPoint(x: to.x - head * cos(angle + .pi / 6), y: to.y - head * sin(angle + .pi / 6))
        let headPath = NSBezierPath()
        headPath.move(to: to)
        headPath.line(to: p1)
        headPath.line(to: p2)
        headPath.close()
        headPath.fill()
    }
}

// Canvas that maps drag gestures to image annotations
struct CanvasView: View {
    let image: NSImage
    let annotations: [DrawableAnnotation]
    let current: DrawableAnnotation?
    let cropRect: CGRect?
    let tool: ImageTool
    @Binding var canvasSize: CGSize
    var onDragStart: (CGPoint) -> Void
    var onDrag: (CGPoint) -> Void
    var onDragEnd: (CGPoint) -> Void

    var body: some View {
        GeometryReader { geo in
            let fit = fittedRect(imageSize: image.size, in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fit.width, height: fit.height)
                    .position(x: fit.midX, y: fit.midY)

                Canvas { ctx, size in
                    let all = annotations + (current.map { [$0] } ?? [])
                    for ann in all {
                        drawAnnotation(ann, in: &ctx)
                    }
                    if let cropRect {
                        let path = Path(cropRect)
                        ctx.stroke(path, with: .color(.yellow), lineWidth: 2)
                        ctx.fill(Path(CGRect(origin: .zero, size: size)).subtracting(path), with: .color(.black.opacity(0.35)))
                    }
                }
                .frame(width: fit.width, height: fit.height)
                .position(x: fit.midX, y: fit.midY)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let p = value.location
                            if value.translation == .zero {
                                onDragStart(p)
                            } else {
                                onDrag(p)
                            }
                        }
                        .onEnded { value in
                            onDragEnd(value.location)
                        }
                )
                .onAppear {
                    canvasSize = fit.size
                }
                .onChange(of: geo.size) { _, _ in
                    canvasSize = fit.size
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    private func drawAnnotation(_ ann: DrawableAnnotation, in ctx: inout GraphicsContext) {
        switch ann.tool {
        case .pen, .highlight:
            guard ann.points.count > 1 else { return }
            var path = Path()
            path.addLines(ann.points)
            let width = ann.tool == .highlight ? ann.lineWidth * 3 : ann.lineWidth
            let col = ann.tool == .highlight ? ann.color.opacity(0.35) : ann.color
            ctx.stroke(path, with: .color(col), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        case .rect:
            guard let a = ann.points.first, let b = ann.points.last else { return }
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            ctx.stroke(Path(r), with: .color(ann.color), lineWidth: ann.lineWidth)
        case .arrow:
            guard let a = ann.points.first, let b = ann.points.last else { return }
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            ctx.stroke(path, with: .color(ann.color), style: StrokeStyle(lineWidth: ann.lineWidth, lineCap: .round))
        case .text:
            guard let p = ann.points.first else { return }
            let text = Text(ann.text).font(.system(size: ann.fontSize, weight: .semibold)).foregroundColor(ann.color)
            ctx.draw(text, at: p, anchor: .topLeading)
        default:
            break
        }
    }
}
