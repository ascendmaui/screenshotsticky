import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CoreImage

// MARK: - Tools

enum ImageTool: String, CaseIterable, Identifiable {
    case select, crop, pen, highlight, line, arrow, rect, ellipse, text, blurBrush, pixelate, number

    var id: String { rawValue }

    var title: String {
        switch self {
        case .select: return "Select"
        case .crop: return "Crop"
        case .pen: return "Pen"
        case .highlight: return "Marker"
        case .line: return "Line"
        case .arrow: return "Arrow"
        case .rect: return "Rect"
        case .ellipse: return "Oval"
        case .text: return "Text"
        case .blurBrush: return "Blur"
        case .pixelate: return "Pixel"
        case .number: return "Step"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .pen: return "pencil.tip"
        case .highlight: return "highlighter"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .rect: return "rectangle"
        case .ellipse: return "oval"
        case .text: return "textformat"
        case .blurBrush: return "drop.fill"
        case .pixelate: return "square.grid.3x3.fill"
        case .number: return "list.number"
        }
    }
}

struct DrawableAnnotation: Identifiable, Equatable {
    let id: UUID
    var tool: ImageTool
    var points: [CGPoint]
    var color: Color
    var lineWidth: CGFloat
    var text: String
    var fontSize: CGFloat
    var number: Int
    var showBox: Bool
    var boxFill: Color

    init(
        id: UUID = UUID(),
        tool: ImageTool,
        points: [CGPoint],
        color: Color,
        lineWidth: CGFloat,
        text: String = "",
        fontSize: CGFloat = 22,
        number: Int = 1,
        showBox: Bool = false,
        boxFill: Color = .black.opacity(0.7)
    ) {
        self.id = id
        self.tool = tool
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

private struct ImageSnapshot {
    var image: NSImage
    var annotations: [DrawableAnnotation]
}

// MARK: - Main editor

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
    @State private var cropRect: CGRect?
    @State private var isDraggingCrop = false
    @State private var textDraft = "Label"
    @State private var fontSize: CGFloat = 22
    @State private var textShowBox = true
    @State private var textBoxFill: Color = .black.opacity(0.75)
    @State private var canvasSize: CGSize = .zero
    @State private var undoStack: [ImageSnapshot] = []
    @State private var redoStack: [ImageSnapshot] = []
    @State private var zoom: CGFloat = 1
    @State private var brightness: Double = 0
    @State private var contrast: Double = 1
    @State private var saturation: Double = 1
    @State private var stepCounter = 1
    @State private var isDropTargeted = false
    @State private var aiBusy = false
    @State private var aiSuggestions: [String] = []
    @State private var status = ""
    @State private var selectedFilter = "None"

    private let filters: [(String, String?)] = [
        ("None", nil),
        ("Mono", "CIPhotoEffectMono"),
        ("Noir", "CIPhotoEffectNoir"),
        ("Fade", "CIPhotoEffectFade"),
        ("Chrome", "CIPhotoEffectChrome"),
        ("Instant", "CIPhotoEffectInstant"),
        ("Process", "CIPhotoEffectProcess"),
        ("Tonal", "CIPhotoEffectTonal")
    ]

    private let swatches: [Color] = [.red, .orange, .yellow, .green, .mint, .cyan, .blue, .purple, .pink, .white, .black]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                toolRail
                Divider()
                canvasArea
                Divider()
                inspector
                    .frame(width: EditorTheme.sidebarWidth)
            }
            Divider()
            bottomBar
        }
        .background(EditorTheme.canvasBackground)
        .onAppear {
            baseImage = NSImage(contentsOf: item.fileURL)
            Task { await loadSuggestions() }
        }
        .onDrop(of: DropImport.mediaTypes, isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if isDropTargeted { DropOverlay(message: "Drop screenshot / image from sticky bar") }
        }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 12) {
            Label("Image Studio", systemImage: "photo.on.rectangle.angled")
                .font(.headline)
            if !status.isEmpty {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(undoStack.isEmpty)
                .help("Undo")
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(redoStack.isEmpty)
                .help("Redo")
            Divider().frame(height: 18)
            Button { zoom = max(0.4, zoom - 0.1) } label: { Image(systemName: "minus.magnifyingglass") }
            Text("\(Int(zoom * 100))%")
                .font(.caption.monospacedDigit())
                .frame(width: 40)
            Button { zoom = min(3, zoom + 0.1) } label: { Image(systemName: "plus.magnifyingglass") }
            Button { zoom = 1 } label: { Text("Fit").font(.caption) }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var toolRail: some View {
        ScrollView {
            VStack(spacing: 4) {
                ForEach(ImageTool.allCases) { t in
                    EditorToolButton(title: t.title, systemImage: t.systemImage, selected: tool == t) {
                        tool = t
                    }
                }
            }
            .padding(8)
        }
        .frame(width: 70)
        .background(EditorTheme.panelBackground)
    }

    // MARK: Canvas

    private var canvasArea: some View {
        GeometryReader { geo in
            ZStack {
                EditorTheme.canvasBackground
                if let baseImage {
                    ScrollView([.horizontal, .vertical]) {
                        ImageCanvasView(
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
                        .frame(
                            width: max(geo.size.width, fitSize(baseImage, in: geo.size).width * zoom),
                            height: max(geo.size.height, fitSize(baseImage, in: geo.size).height * zoom)
                        )
                        .scaleEffect(zoom, anchor: .center)
                    }
                } else {
                    ProgressView("Loading…")
                }
            }
        }
    }

    private func fitSize(_ image: NSImage, in container: CGSize) -> CGSize {
        let s = min(container.width / max(image.size.width, 1), container.height / max(image.size.height, 1))
        return CGSize(width: image.size.width * s, height: image.size.height * s)
    }

    // MARK: Inspector

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                EditorSectionHeader(title: "Stroke")
                ColorPicker("Color", selection: $color)
                HStack {
                    ForEach(Array(swatches.enumerated()), id: \.offset) { _, c in
                        Circle()
                            .fill(c)
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 1))
                            .onTapGesture { color = c }
                    }
                }
                labeledSlider("Width", value: $lineWidth, range: 1...28)

                if tool == .text || tool == .number {
                    EditorSectionHeader(title: "Text box")
                    TextField("Text", text: $textDraft)
                        .textFieldStyle(.roundedBorder)
                    labeledSlider("Size", value: $fontSize, range: 12...96)
                    Toggle("Background box", isOn: $textShowBox)
                    if textShowBox {
                        ColorPicker("Box fill", selection: $textBoxFill)
                    }
                }

                EditorSectionHeader(title: "Adjust")
                labeledSlider("Brightness", value: $brightness, range: -0.4...0.4)
                labeledSlider("Contrast", value: $contrast, range: 0.5...1.8)
                labeledSlider("Saturation", value: $saturation, range: 0...2)
                Button("Apply Adjustments") { applyAdjustments() }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)

                EditorSectionHeader(title: "Filters")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 70), spacing: 6)], spacing: 6) {
                    ForEach(filters, id: \.0) { name, _ in
                        EditorChip(title: name, selected: selectedFilter == name) {
                            selectedFilter = name
                            applyFilter(name)
                        }
                    }
                }

                EditorSectionHeader(title: "AI Assist")
                VStack(spacing: 8) {
                    Button {
                        Task { await runAutoEnhance() }
                    } label: {
                        Label(aiBusy ? "Working…" : "Auto Enhance", systemImage: "sparkles")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(aiBusy || baseImage == nil)

                    Button {
                        Task { await loadSuggestions() }
                    } label: {
                        Label("Suggest Labels (OCR)", systemImage: "text.viewfinder")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(aiBusy)

                    Button {
                        applySharpen()
                    } label: {
                        Label("Smart Sharpen", systemImage: "camera.filters")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }

                if !aiSuggestions.isEmpty {
                    EditorSectionHeader(title: "Suggested")
                    FlowSuggestions(items: aiSuggestions) { s in
                        textDraft = s
                        tool = .text
                        status = "Click canvas to place “\(s)”"
                    }
                }

                EditorSectionHeader(title: "Quick")
                HStack {
                    Button("Clear Marks") { pushUndo(); annotations.removeAll(); cropRect = nil }
                    Button("Reset Image") { reloadOriginal() }
                }
                .buttonStyle(.bordered)
            }
            .padding(12)
        }
        .background(EditorTheme.panelBackground)
    }

    private func labeledSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    private func labeledSlider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.caption)
                Spacer()
                Text("\(Int(value.wrappedValue))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }

    // MARK: Bottom

    private var bottomBar: some View {
        HStack {
            Text("Drag tools on canvas · Drop images · Double-click tile elsewhere to reopen")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Button("Save Copy") { save() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
        }
        .padding(12)
        .background(EditorTheme.panelBackground)
    }

    // MARK: Drawing

    private func handleDragStart(at point: CGPoint) {
        switch tool {
        case .crop:
            cropRect = CGRect(origin: point, size: .zero)
            isDraggingCrop = true
        case .text:
            pushUndo()
            var ann = DrawableAnnotation(tool: .text, points: [point], color: color, lineWidth: lineWidth)
            ann.text = textDraft
            ann.fontSize = fontSize
            ann.showBox = textShowBox
            ann.boxFill = textBoxFill
            annotations.append(ann)
        case .number:
            pushUndo()
            var ann = DrawableAnnotation(tool: .number, points: [point], color: color, lineWidth: lineWidth)
            ann.number = stepCounter
            ann.text = textDraft
            ann.fontSize = fontSize
            annotations.append(ann)
            stepCounter += 1
        case .select:
            break
        case .pen, .highlight, .line, .arrow, .rect, .ellipse, .blurBrush, .pixelate:
            current = DrawableAnnotation(tool: tool, points: [point], color: color, lineWidth: lineWidth)
        }
    }

    private func handleDrag(at point: CGPoint) {
        switch tool {
        case .crop:
            guard isDraggingCrop, var r = cropRect else { return }
            r.size = CGSize(width: point.x - r.origin.x, height: point.y - r.origin.y)
            cropRect = r
        case .text, .number, .select:
            break
        case .pen, .highlight, .line, .arrow, .rect, .ellipse, .blurBrush, .pixelate:
            current?.points.append(point)
        }
    }

    private func handleDragEnd(at point: CGPoint) {
        switch tool {
        case .crop:
            isDraggingCrop = false
            if var r = cropRect {
                if r.width < 0 { r.origin.x += r.width; r.size.width = -r.width }
                if r.height < 0 { r.origin.y += r.height; r.size.height = -r.height }
                cropRect = r
            }
        case .text, .number, .select:
            break
        case .pen, .highlight, .line, .arrow, .rect, .ellipse, .blurBrush, .pixelate:
            if let current {
                pushUndo()
                annotations.append(current)
            }
            current = nil
        }
    }

    // MARK: History / transforms

    private func pushUndo() {
        guard let baseImage else { return }
        undoStack.append(ImageSnapshot(image: baseImage, annotations: annotations))
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func undo() {
        guard let snap = undoStack.popLast() else { return }
        if let baseImage {
            redoStack.append(ImageSnapshot(image: baseImage, annotations: annotations))
        }
        baseImage = snap.image
        annotations = snap.annotations
    }

    private func redo() {
        guard let snap = redoStack.popLast() else { return }
        if let baseImage {
            undoStack.append(ImageSnapshot(image: baseImage, annotations: annotations))
        }
        baseImage = snap.image
        annotations = snap.annotations
    }

    private func reloadOriginal() {
        pushUndo()
        baseImage = NSImage(contentsOf: item.fileURL)
        annotations.removeAll()
        cropRect = nil
        selectedFilter = "None"
        status = "Reloaded original"
    }

    private func applyAdjustments() {
        guard let baseImage else { return }
        pushUndo()
        if let out = AIAssist.adjust(
            baseImage,
            brightness: Float(brightness),
            contrast: Float(contrast),
            saturation: Float(saturation)
        ) {
            self.baseImage = out
            status = "Adjustments applied"
        }
    }

    private func applyFilter(_ name: String) {
        guard let baseImage else { return }
        if name == "None" {
            // don't reload silently — user can Reset
            return
        }
        guard let ciName = filters.first(where: { $0.0 == name })?.1 else { return }
        pushUndo()
        // Apply on current pixels
        if let filtered = AIAssist.applyFilter(baseImage, name: ciName) {
            self.baseImage = filtered
            status = "Filter: \(name)"
        }
    }

    private func applySharpen() {
        guard let baseImage else { return }
        pushUndo()
        if let out = AIAssist.sharpen(baseImage) {
            self.baseImage = out
            status = "Sharpened"
        }
    }

    private func runAutoEnhance() async {
        guard let baseImage else { return }
        aiBusy = true
        defer { aiBusy = false }
        pushUndo()
        if let out = AIAssist.autoEnhance(baseImage) {
            await MainActor.run {
                self.baseImage = out
                status = "AI Auto Enhance applied"
            }
        }
    }

    private func loadSuggestions() async {
        guard let baseImage else { return }
        aiBusy = true
        defer { aiBusy = false }
        let labels = await AIAssist.suggestLabels(from: baseImage)
        await MainActor.run {
            aiSuggestions = labels
            status = "OCR found \(labels.count) suggestions"
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        Task {
            let urls = await DropImport.urls(from: providers)
            for url in urls where DropImport.isImage(url) {
                if let img = NSImage(contentsOf: url) {
                    await MainActor.run {
                        pushUndo()
                        baseImage = img
                        annotations.removeAll()
                        status = "Loaded \(url.lastPathComponent)"
                    }
                    break
                }
            }
        }
        return true
    }

    // MARK: Save / crop bake

    private func save() {
        // Apply crop first if set
        if cropRect != nil {
            applyCrop()
        }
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

    private func applyCrop() {
        guard let image = baseImage, let crop = cropRect, canvasSize.width > 0, canvasSize.height > 0 else { return }
        pushUndo()
        let imgSize = image.size
        let scaleX = imgSize.width / canvasSize.width
        let scaleY = imgSize.height / canvasSize.height
        let imgCrop = CGRect(
            x: crop.minX * scaleX,
            y: (canvasSize.height - crop.maxY) * scaleY,
            width: crop.width * scaleX,
            height: crop.height * scaleY
        )
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let px = CGFloat(cg.width) / imgSize.width
        let py = CGFloat(cg.height) / imgSize.height
        let pixelRect = CGRect(
            x: imgCrop.origin.x * px,
            y: imgCrop.origin.y * py,
            width: imgCrop.width * px,
            height: imgCrop.height * py
        ).integral
        guard let cropped = cg.cropping(to: pixelRect) else { return }
        baseImage = NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
        annotations.removeAll()
        cropRect = nil
        canvasSize = .zero
        status = "Crop applied"
    }

    private func renderFinalImage() -> NSImage? {
        guard let baseImage else { return nil }
        let size = baseImage.size
        let image = NSImage(size: size)
        image.lockFocus()
        baseImage.draw(in: NSRect(origin: .zero, size: size))

        let scaleX = canvasSize.width > 0 ? size.width / canvasSize.width : 1
        let scaleY = canvasSize.height > 0 ? size.height / canvasSize.height : 1
        let avg = (scaleX + scaleY) / 2

        for ann in annotations {
            let nsColor = NSColor(ann.color)
            nsColor.setStroke()
            nsColor.setFill()
            drawAnnotation(ann, scaleX: scaleX, scaleY: scaleY, avg: avg, canvasH: canvasSize.height)
        }
        image.unlockFocus()
        return image
    }

    private func drawAnnotation(_ ann: DrawableAnnotation, scaleX: CGFloat, scaleY: CGFloat, avg: CGFloat, canvasH: CGFloat) {
        let map = { (p: CGPoint) -> CGPoint in
            CGPoint(x: p.x * scaleX, y: (canvasH - p.y) * scaleY)
        }
        switch ann.tool {
        case .pen, .highlight, .blurBrush, .pixelate:
            let path = NSBezierPath()
            let pts = ann.points.map(map)
            guard let first = pts.first else { return }
            path.move(to: first)
            for p in pts.dropFirst() { path.line(to: p) }
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            if ann.tool == .highlight {
                NSColor(ann.color).withAlphaComponent(0.35).setStroke()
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
            if ann.tool == .arrow {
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
            let path = ann.tool == .rect ? NSBezierPath(rect: r) : NSBezierPath(ovalIn: r)
            path.lineWidth = ann.lineWidth * avg
            path.stroke()
        case .text:
            guard let p = ann.points.first else { return }
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: ann.fontSize * avg, weight: .semibold),
                .foregroundColor: NSColor(ann.color)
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
                NSColor(ann.boxFill).setFill()
                NSBezierPath(roundedRect: bubble, xRadius: 6 * avg, yRadius: 6 * avg).fill()
                NSColor.black.setStroke()
                let border = NSBezierPath(roundedRect: bubble, xRadius: 6 * avg, yRadius: 6 * avg)
                border.lineWidth = 1.25 * avg
                border.stroke()
            }
            str.draw(at: pt, withAttributes: attrs)
        case .number:
            guard let p = ann.points.first else { return }
            let r: CGFloat = 14 * avg
            let center = CGPoint(x: p.x * scaleX, y: (canvasH - p.y) * scaleY)
            let circle = NSBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            NSColor(ann.color).setFill()
            circle.fill()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.boldSystemFont(ofSize: 14 * avg),
                .foregroundColor: NSColor.white
            ]
            let s = "\(ann.number)" as NSString
            let sz = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: center.x - sz.width / 2, y: center.y - sz.height / 2), withAttributes: attrs)
        case .crop, .select:
            break
        }
    }
}

// MARK: - Suggestions wrap

private struct FlowSuggestions: View {
    let items: [String]
    let onPick: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { s in
                Button(s) { onPick(s) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }
}

// MARK: - Canvas

struct ImageCanvasView: View {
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
                    for ann in all { drawAnnotation(ann, in: &ctx) }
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
                            if value.translation == .zero { onDragStart(value.location) }
                            else { onDrag(value.location) }
                        }
                        .onEnded { value in onDragEnd(value.location) }
                )
                .onAppear { canvasSize = fit.size }
                .onChange(of: geo.size) { _, _ in canvasSize = fit.size }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func fittedRect(imageSize: CGSize, in container: CGSize) -> CGRect {
        let scale = min(container.width / max(imageSize.width, 1), container.height / max(imageSize.height, 1))
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(x: (container.width - w) / 2, y: (container.height - h) / 2, width: w, height: h)
    }

    private func drawAnnotation(_ ann: DrawableAnnotation, in ctx: inout GraphicsContext) {
        switch ann.tool {
        case .pen, .highlight, .blurBrush, .pixelate:
            guard ann.points.count > 1 else { return }
            var path = Path(); path.addLines(ann.points)
            let width = (ann.tool == .highlight) ? ann.lineWidth * 3 : ann.lineWidth
            let col = (ann.tool == .highlight) ? ann.color.opacity(0.35) : ann.color
            ctx.stroke(path, with: .color(col), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        case .line, .arrow:
            guard let a = ann.points.first, let b = ann.points.last else { return }
            var path = Path(); path.move(to: a); path.addLine(to: b)
            ctx.stroke(path, with: .color(ann.color), style: StrokeStyle(lineWidth: ann.lineWidth, lineCap: .round))
            if ann.tool == .arrow {
                // simple head
                let angle = atan2(b.y - a.y, b.x - a.x)
                let head: CGFloat = 12
                let p1 = CGPoint(x: b.x - head * cos(angle - .pi / 6), y: b.y - head * sin(angle - .pi / 6))
                let p2 = CGPoint(x: b.x - head * cos(angle + .pi / 6), y: b.y - head * sin(angle + .pi / 6))
                var tri = Path(); tri.move(to: b); tri.addLine(to: p1); tri.addLine(to: p2); tri.closeSubpath()
                ctx.fill(tri, with: .color(ann.color))
            }
        case .rect, .ellipse:
            guard let a = ann.points.first, let b = ann.points.last else { return }
            let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            if ann.tool == .rect {
                ctx.stroke(Path(r), with: .color(ann.color), lineWidth: ann.lineWidth)
            } else {
                ctx.stroke(Path(ellipseIn: r), with: .color(ann.color), lineWidth: ann.lineWidth)
            }
        case .text:
            guard let p = ann.points.first else { return }
            let approxW = CGFloat(ann.text.count) * ann.fontSize * 0.55 + 20
            let approxH = ann.fontSize + 14
            if ann.showBox {
                let box = CGRect(x: p.x - 8, y: p.y - 4, width: approxW, height: approxH)
                ctx.fill(Path(roundedRect: box, cornerRadius: 6), with: .color(ann.boxFill))
                ctx.stroke(Path(roundedRect: box, cornerRadius: 6), with: .color(.black), lineWidth: 1.25)
            }
            ctx.draw(
                Text(ann.text).font(.system(size: ann.fontSize, weight: .semibold)).foregroundColor(ann.color),
                at: p,
                anchor: .topLeading
            )
        case .number:
            guard let p = ann.points.first else { return }
            let r: CGFloat = 14
            let circle = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            ctx.fill(circle, with: .color(ann.color))
            ctx.draw(Text("\(ann.number)").font(.system(size: 12, weight: .bold)).foregroundColor(.white), at: p, anchor: .center)
        case .select, .crop:
            break
        }
    }
}

// Keep old name alias used by older code paths
typealias CanvasView = ImageCanvasView
