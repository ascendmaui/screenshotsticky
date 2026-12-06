import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers
import AVKit
import ScreenshotStickyCore

// MARK: - Models

struct TimelineClip: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var name: String
    var inPoint: Double
    var outPoint: Double
    var duration: Double

    var usableDuration: Double {
        VideoTimelineMath.usableDuration(inPoint: inPoint, outPoint: outPoint)
    }

    init(id: UUID = UUID(), url: URL, name: String? = nil, inPoint: Double = 0, outPoint: Double? = nil, duration: Double) {
        self.id = id
        self.url = url
        self.name = name ?? url.lastPathComponent
        let clamped = VideoTimelineMath.clampInOut(
            inPoint: inPoint,
            outPoint: outPoint ?? duration,
            duration: duration
        )
        self.inPoint = clamped.inPoint
        self.outPoint = clamped.outPoint
        self.duration = max(duration, VideoTimelineMath.minClipDuration)
    }
}

struct TextOverlay: Identifiable, Equatable {
    let id: UUID
    var text: String
    var start: Double
    var duration: Double
    var position: UnitPoint
    var fontSize: CGFloat
    var textColor: Color
    var boxFill: Color
    var showBox: Bool

    init(
        id: UUID = UUID(),
        text: String,
        start: Double,
        duration: Double = 2.5,
        position: UnitPoint = .bottom,
        fontSize: CGFloat = 36,
        textColor: Color = .white,
        boxFill: Color = .black.opacity(0.65),
        showBox: Bool = true
    ) {
        self.id = id
        self.text = text
        self.start = start
        self.duration = duration
        self.position = position
        self.fontSize = fontSize
        self.textColor = textColor
        self.boxFill = boxFill
        self.showBox = showBox
    }
}

// MARK: - Editor

@MainActor
struct VideoEditorView: View {
    let item: CaptureItem
    var onSave: (URL) -> Void
    var onCancel: () -> Void
    @ObservedObject private var billing = BillingStore.shared

    @State private var player: AVPlayer?
    @State private var clips: [TimelineClip] = []
    @State private var selectedClipID: UUID?
    @State private var captions: [TimedCaption] = []
    @State private var overlays: [TextOverlay] = []
    @State private var duration: Double = 0
    @State private var currentTime: Double = 0
    @State private var isExporting = false
    @State private var isTranscribing = false
    @State private var statusMessage = ""
    @State private var timeObserver: Any?
    @State private var isDropTargeted = false
    @State private var overlayDraft = "Title"
    @State private var overlayStart: Double = 0
    @State private var overlayFontSize: CGFloat = 36
    @State private var overlayTextColor: Color = .white
    @State private var overlayBoxColor: Color = .black.opacity(0.7)
    @State private var overlayShowBox = true
    @State private var stillDuration: Double = 3
    @State private var captionDraft = ""
    @State private var voiceoverURL: URL?
    @State private var isRecordingVO = false
    @State private var audioRecorder: AVAudioRecorder?
    @State private var includeCaptionsInExport = true
    @State private var includeVoiceover = true
    @State private var scriptDraft = ""
    @State private var showShortcuts = false
    @FocusState private var editorFocused: Bool

    // MARK: Redaction (free Region Redact tool)
    @State private var redactionRegions: [RedactionRegion] = []
    @State private var redactIsSolid = false
    @State private var redactStrength: CGFloat = 1.0
    @State private var redactColor: Color = .black
    @State private var isRedactToolActive = false
    @State private var redactDragStart: CGPoint?
    @State private var redactDraftRect: CGRect?
    @State private var videoSize: CGSize = .zero

    // MARK: Pro Tools (ffmpeg, premium-gated)
    @State private var proToolResult: FFmpegProToolResult?
    @State private var proToolStatus = ""
    @State private var proToolProgress: Double = 0
    @State private var showingProToolsPaywall = false

    private var timelineDuration: Double {
        clips.reduce(0) { $0 + $1.usableDuration }
    }

    private var selectedClip: TimelineClip? {
        clips.first { $0.id == selectedClipID }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                // Preview + timeline
                VStack(spacing: 0) {
                    preview
                    Divider()
                    timeline
                }
                Divider()
                inspector
                    .frame(width: EditorTheme.sidebarWidth + 20)
            }
            Divider()
            bottomBar
        }
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
        .focusable()
        .focused($editorFocused)
        .onAppear {
            setup()
            editorFocused = true
        }
        .onDisappear { teardown() }
        .onDrop(of: DropImport.mediaTypes, isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .overlay {
            if isDropTargeted {
                DropOverlay(message: "Drop videos, screenshots, or audio")
            }
        }
        // Keyboard shortcuts
        .onKeyPress(.space) {
            togglePlay()
            return .handled
        }
        .onKeyPress("s") {
            splitAtPlayhead()
            return .handled
        }
        .onKeyPress("t") {
            addTextOverlay()
            return .handled
        }
        .onKeyPress("c") {
            Task { await autoCaption() }
            return .handled
        }
        .onKeyPress("i") {
            addClipsFromPicker()
            return .handled
        }
        .onKeyPress(.delete) {
            deleteSelectedClip()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            seek(to: max(0, currentTime - 1))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            seek(to: min(timelineDuration, currentTime + 1))
            return .handled
        }
        .background {
            Button("") { Task { await export() } }
                .keyboardShortcut("e", modifiers: .command)
                .opacity(0)
            Button("") { showShortcuts.toggle() }
                .keyboardShortcut("/", modifiers: .command)
                .opacity(0)
            Button("") { deleteSelectedClip() }
                .keyboardShortcut(.delete, modifiers: [])
                .opacity(0)
        }
        .sheet(isPresented: $showShortcuts) {
            shortcutsSheet
        }
        .sheet(isPresented: $showingProToolsPaywall) {
            ProToolsPaywallView()
        }
    }

    private var shortcutsSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Video Studio shortcuts").font(.title3.weight(.bold))
            Group {
                shortcutRow("Space", "Play / Pause")
                shortcutRow("S", "Split at playhead")
                shortcutRow("T", "Add text box at playhead")
                shortcutRow("C", "AI captions")
                shortcutRow("I", "Import clips / images")
                shortcutRow("← / →", "Seek 1s")
                shortcutRow("Delete", "Remove selected clip")
                shortcutRow("⌘E", "Export")
                shortcutRow("⌘/", "This help")
            }
            Text("Drop screenshots or videos from the sticky bar onto this window to stitch them.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            Button("Close") { showShortcuts = false }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(20)
        .frame(width: 360)
    }

    private func shortcutRow(_ key: String, _ label: String) -> some View {
        HStack {
            Text(key).font(.body.monospaced().weight(.semibold)).frame(width: 90, alignment: .leading)
            Text(label).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func togglePlay() {
        if player?.timeControlStatus == .playing { player?.pause() } else { player?.play() }
    }

    private func addTextOverlay() {
        overlays.append(
            TextOverlay(
                text: overlayDraft.isEmpty ? "Text" : overlayDraft,
                start: currentTime,
                duration: 2.5,
                fontSize: overlayFontSize,
                textColor: overlayTextColor,
                boxFill: overlayBoxColor,
                showBox: overlayShowBox
            )
        )
        statusMessage = "Text box added at \(format(currentTime))"
    }

    // MARK: Redaction

    private func addRedactionRegion() {
        // Default region: centered, covering 25% of the frame.
        let r = CGRect(x: 0.375, y: 0.375, width: 0.25, height: 0.25)
        let kind: RedactionRegion.Kind
        if redactIsSolid {
            kind = .solid(color: NSColor(redactColor).cgColor)
        } else {
            kind = .blur(strength: redactStrength)
        }
        redactionRegions.append(RedactionRegion(rect: r, kind: kind))
        statusMessage = "Redaction region added (\(redactionRegions.count))"
    }

    private func redactedVideoComposition(composition: AVComposition) -> AVMutableVideoComposition {
        guard !redactionRegions.isEmpty else {
            let vc = AVMutableVideoComposition(propertiesOf: composition)
            vc.frameDuration = CMTime(value: 1, timescale: 600)
            return vc
        }
        let regions = redactionRegions
        return AVMutableVideoComposition(asset: composition, applyingCIFiltersWithHandler: { request in
            let output = RedactionFilterGraph.apply(regions: regions, to: request.sourceImage)
            request.finish(with: output, context: nil)
        })
    }

    /// Map a point in the preview view's coordinate space to a normalized 0..1 rect origin.
    /// The preview uses .resizeAspect gravity, so letterboxing must be compensated.
    private func previewPointToNormalized(_ point: CGPoint, in size: CGSize, videoSize: CGSize) -> CGPoint {
        let scale = min(size.width / max(videoSize.width, 1), size.height / max(videoSize.height, 1))
        let fittedW = videoSize.width * scale
        let fittedH = videoSize.height * scale
        let offsetX = (size.width - fittedW) / 2
        let offsetY = (size.height - fittedH) / 2
        let nx = max(0, min(1, (point.x - offsetX) / max(fittedW, 1)))
        let ny = max(0, min(1, (point.y - offsetY) / max(fittedH, 1)))
        return CGPoint(x: nx, y: ny)
    }

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            Label("Video Studio", systemImage: "film.stack")
                .font(.headline)
            if isExporting || isTranscribing {
                ProgressView().controlSize(.small)
            }
            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button { showShortcuts = true } label: { Image(systemName: "keyboard") }
                .help("Shortcuts ⌘/")
            Button { seek(to: max(0, currentTime - 1)) } label: { Image(systemName: "gobackward.1") }
            Button { togglePlay() } label: {
                Image(systemName: player?.timeControlStatus == .playing ? "pause.fill" : "play.fill")
            }
            Button { seek(to: min(timelineDuration, currentTime + 1)) } label: { Image(systemName: "goforward.1") }
            Text("\(format(currentTime)) / \(format(timelineDuration))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 90, alignment: .trailing)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(EditorTheme.panelBackground)
    }

    // MARK: Preview

    private var preview: some View {
        ZStack {
            Color(red: 0.16, green: 0.16, blue: 0.20)
            if let player {
                SafeVideoPlayerView(player: player)
            } else {
                ProgressView("Loading…").tint(.white)
            }
            // Redaction region drawing overlay
            if isRedactToolActive {
                RedactionCanvas(
                    regions: $redactionRegions,
                    draftRect: redactDraftRect,
                    dragStart: $redactDragStart,
                    videoSize: videoSize,
                    onDragEnd: { normalizedRect in
                        guard !normalizedRect.isEmpty else { return }
                        let kind: RedactionRegion.Kind
                        if redactIsSolid {
                            kind = .solid(color: NSColor(redactColor).cgColor)
                        } else {
                            kind = .blur(strength: redactStrength)
                        }
                        redactionRegions.append(RedactionRegion(rect: normalizedRect, kind: kind))
                        redactDraftRect = nil
                        redactDragStart = nil
                        statusMessage = "Redaction region added (\(redactionRegions.count))"
                    }
                )
            }
            // Live caption preview
            if let cap = captions.first(where: { currentTime >= $0.start && currentTime <= $0.end }) {
                VStack {
                    Spacer()
                    Text(cap.text)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(radius: 2)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                        .padding(.bottom, 24)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 360)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard isRedactToolActive else { return }
                    if value.translation == .zero {
                        redactDragStart = value.location
                        redactDraftRect = .zero
                    } else {
                        guard let start = redactDragStart else { return }
                        let size = CGSize(width: 360, height: 360)
                        let p0 = previewPointToNormalized(start, in: size, videoSize: videoSize)
                        let p1 = previewPointToNormalized(value.location, in: size, videoSize: videoSize)
                        let rect = CGRect(
                            x: min(p0.x, p1.x),
                            y: min(p0.y, p1.y),
                            width: abs(p1.x - p0.x),
                            height: abs(p1.y - p0.y)
                        )
                        redactDraftRect = rect
                    }
                }
                .onEnded { value in
                    guard isRedactToolActive, let start = redactDragStart,
                          let draft = redactDraftRect, draft.width > 0.01, draft.height > 0.01 else {
                        redactDraftRect = nil
                        redactDragStart = nil
                        return
                    }
                    let size = CGSize(width: 360, height: 360)
                    let p0 = previewPointToNormalized(start, in: size, videoSize: videoSize)
                    let p1 = previewPointToNormalized(value.location, in: size, videoSize: videoSize)
                    let rect = CGRect(
                        x: min(p0.x, p1.x),
                        y: min(p0.y, p1.y),
                        width: abs(p1.x - p0.x),
                        height: abs(p1.y - p0.y)
                    )
                    let kind: RedactionRegion.Kind
                    if redactIsSolid {
                        kind = .solid(color: NSColor(redactColor).cgColor)
                    } else {
                        kind = .blur(strength: redactStrength)
                    }
                    redactionRegions.append(RedactionRegion(rect: rect, kind: kind))
                    redactDraftRect = nil
                    redactDragStart = nil
                    statusMessage = "Redaction region added (\(redactionRegions.count))"
                }
        )
    }

    // MARK: Timeline

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Timeline").font(.subheadline.weight(.semibold))
                Spacer()
                Button { addClipsFromPicker() } label: { Label("Add Clip", systemImage: "plus") }
                Button { splitAtPlayhead() } label: { Label("Split", systemImage: "scissors") }
                Button(role: .destructive) { deleteSelectedClip() } label: { Label("Delete", systemImage: "trash") }
                    .disabled(selectedClipID == nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 6) {
                    ForEach(clips) { clip in
                        clipBlock(clip)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(height: 72)

            // Playhead scrubber across full composition duration
            VStack(alignment: .leading, spacing: 4) {
                Slider(
                    value: Binding(
                        get: { currentTime },
                        set: { seek(to: $0) }
                    ),
                    in: 0...max(timelineDuration, 0.1)
                )
                if let clip = selectedClip {
                    Text("Selected: \(clip.name)  in \(format(clip.inPoint)) → \(format(clip.outPoint))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text("In")
                        Slider(
                            value: Binding(
                                get: { clip.inPoint },
                                set: { v in updateSelectedClip { $0.inPoint = min(v, $0.outPoint - 0.05) } }
                            ),
                            in: 0...max(clip.duration, 0.1)
                        )
                        Text("Out")
                        Slider(
                            value: Binding(
                                get: { clip.outPoint },
                                set: { v in updateSelectedClip { $0.outPoint = max(v, $0.inPoint + 0.05) } }
                            ),
                            in: 0...max(clip.duration, 0.1)
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(EditorTheme.panelBackground)
    }

    private func clipBlock(_ clip: TimelineClip) -> some View {
        let selected = clip.id == selectedClipID
        let width = max(64, CGFloat(clip.usableDuration) * 36)
        return VStack(alignment: .leading, spacing: 4) {
            Text(clip.name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
            Text(format(clip.usableDuration))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(width: width, height: 56, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 1)
        )
        .onTapGesture { selectedClipID = clip.id }
        .contextMenu {
            Button("Move Left") { moveClip(clip.id, dir: -1) }
            Button("Move Right") { moveClip(clip.id, dir: 1) }
            Button("Delete", role: .destructive) {
                clips.removeAll { $0.id == clip.id }
                if selectedClipID == clip.id { selectedClipID = clips.first?.id }
            }
        }
    }

    // MARK: Inspector

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                EditorSectionHeader(title: "Clips")
                Text("\(clips.count) clip(s) · \(format(timelineDuration)) total")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button {
                    addClipsFromPicker()
                } label: {
                    Label("Import Video…", systemImage: "plus.rectangle.on.folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                EditorSectionHeader(title: "Captions")
                HStack {
                    Button {
                        Task { await autoCaption() }
                    } label: {
                        Label(isTranscribing ? "Transcribing…" : "AI Captions", systemImage: "text.bubble")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isTranscribing)
                }
                Toggle("Burn captions on export", isOn: $includeCaptionsInExport)
                HStack {
                    TextField("Caption text", text: $captionDraft)
                        .textFieldStyle(.roundedBorder)
                    Button("Add") {
                        guard !captionDraft.isEmpty else { return }
                        captions.append(TimedCaption(
                            id: UUID(),
                            start: currentTime,
                            end: currentTime + 2.5,
                            text: captionDraft
                        ))
                        captionDraft = ""
                    }
                }
                ForEach(captions.prefix(12)) { cap in
                    HStack {
                        Text("\(format(cap.start))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(cap.text).font(.caption).lineLimit(2)
                        Spacer()
                        Button(role: .destructive) {
                            captions.removeAll { $0.id == cap.id }
                        } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                    }
                }
                if captions.count > 12 {
                    Text("+\(captions.count - 12) more…").font(.caption2).foregroundStyle(.secondary)
                }

                EditorSectionHeader(title: "Text boxes (T)")
                TextField("Text", text: $overlayDraft)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text("Size").font(.caption)
                    Slider(value: $overlayFontSize, in: 14...96)
                    Text("\(Int(overlayFontSize))").font(.caption.monospacedDigit()).frame(width: 28)
                }
                ColorPicker("Text color", selection: $overlayTextColor)
                Toggle("Background box", isOn: $overlayShowBox)
                if overlayShowBox {
                    ColorPicker("Box color", selection: $overlayBoxColor)
                }
                Button("Add text box at playhead (T)") { addTextOverlay() }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                ForEach(overlays) { ov in
                    HStack {
                        Text(ov.text).font(.caption).lineLimit(1)
                        Spacer()
                        Text(format(ov.start)).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        Button(role: .destructive) { overlays.removeAll { $0.id == ov.id } } label: {
                            Image(systemName: "xmark.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }

                EditorSectionHeader(title: "Redact (free)")
                HStack {
                    if isRedactToolActive {
                        Button {
                            isRedactToolActive = false
                            statusMessage = "Redact tool off"
                        } label: {
                            Label("Redacting…", systemImage: "eye.slash.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                    } else {
                        Button {
                            isRedactToolActive = true
                            statusMessage = "Redact tool on — drag on preview to add a region"
                        } label: {
                            Label("Redact", systemImage: "eye.slash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }
                }
                Toggle("Solid box", isOn: $redactIsSolid)
                    .toggleStyle(.switch)
                    .disabled(redactionRegions.isEmpty && !isRedactToolActive)
                if !redactIsSolid {
                    HStack {
                        Text("Blur strength").font(.caption)
                        Slider(value: $redactStrength, in: 0...1)
                        Text("\(Int(redactStrength * 100))%").font(.caption.monospacedDigit()).frame(width: 36)
                    }
                } else {
                    ColorPicker("Box color", selection: $redactColor)
                }
                HStack {
                    Button("Add region at playhead") { addRedactionRegion() }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                    Button("Clear", role: .destructive) { redactionRegions.removeAll() }
                        .buttonStyle(.borderless)
                        .disabled(redactionRegions.isEmpty)
                }
                ForEach(Array(redactionRegions.enumerated()), id: \.element.id) { idx, region in
                    HStack(spacing: 6) {
                        Text("\(idx + 1)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary).frame(width: 16)
                        switch region.kind {
                        case .blur(let s):
                            Text("Blur \(Int(s * 100))%").font(.caption)
                        case .solid(let c):
                            Text("Solid").font(.caption)
                            Circle().fill(Color(c)).frame(width: 8, height: 8)
                        }
                        Spacer()
                        Text(String(format: "%.0f,%.0f %.0f×%.0f",
                                    region.rect.origin.x * 100, region.rect.origin.y * 100,
                                    region.rect.size.width * 100, region.rect.size.height * 100))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Button(role: .destructive) {
                            redactionRegions.removeAll { $0.id == region.id }
                        } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                if !redactionRegions.isEmpty {
                    Text("Rectangles are fixed for the whole clip and stored in normalized 0..1 coordinates.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                EditorSectionHeader(title: "Pro Tools (ffmpeg)")
                if billing.hasProTools {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Unlocked — Premium").font(.caption2).foregroundStyle(.green)
                        ForEach(FFmpegProTool.allCases, id: \.self) { tool in
                            HStack(spacing: 6) {
                                Button {
                                    Task { await runProTool(tool) }
                                } label: {
                                    HStack {
                                        Image(systemName: proToolIcon(tool))
                                        Text(tool.title)
                                        Spacer()
                                        Text(tool.blurb)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isExporting)
                            }
                        }
                        if let result = proToolResult {
                            HStack {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Pro Tool complete").font(.caption).foregroundStyle(.secondary)
                                    Text(result.outputURL.lastPathComponent).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(6)
                            .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                        }
                        if !proToolStatus.isEmpty {
                            Text(proToolStatus).font(.caption2).foregroundStyle(.secondary)
                        }
                        if proToolProgress > 0 {
                            ProgressView(value: proToolProgress)
                                .controlSize(.small)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "lock.fill").foregroundStyle(.orange)
                            Text("Premium required").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Unlock Stitch, Blur Regions, Trim, Compress, Convert, and Watermark with Premium ($10/month or legacy Unlimited/Lifetime).")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                        Button("Upgrade to Premium…") {
                            showingProToolsPaywall = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }

                EditorSectionHeader(title: "Stitch stills")
                HStack {
                    Text("Still length").font(.caption)
                    Slider(value: $stillDuration, in: 0.5...10, step: 0.5)
                    Text(String(format: "%.1fs", stillDuration)).font(.caption.monospacedDigit())
                }
                Text("Drop screenshots from the sticky bar — they become \(String(format: "%.1f", stillDuration))s clips.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                EditorSectionHeader(title: "Voiceover")
                HStack {
                    Button {
                        toggleVoiceover()
                    } label: {
                        Label(
                            isRecordingVO ? "Stop VO" : "Record VO",
                            systemImage: isRecordingVO ? "stop.circle.fill" : "mic.circle.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(isRecordingVO ? .red : nil)
                }
                if voiceoverURL != nil {
                    Label("Voiceover attached", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Toggle("Mix voiceover on export", isOn: $includeVoiceover)
                    Button("Clear VO", role: .destructive) { voiceoverURL = nil }
                        .buttonStyle(.bordered)
                }
                TextField("AI script draft", text: $scriptDraft, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.roundedBorder)
                Button("Draft Script from Captions") {
                    scriptDraft = AIAssist.draftVoiceoverScript(from: captions)
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity)

                EditorSectionHeader(title: "Export")
                Text("Exports a single MP4 with ordered clips, optional captions & voiceover.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .background(EditorTheme.panelBackground)
    }

    private var bottomBar: some View {
        HStack {
            Text("Drop tiles here · Space play · S split · T text · ⌘E export · ⌘/ keys")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", action: onCancel)
                .buttonStyle(.plain)
                .foregroundStyle(GlassStyle.muted)
            Button {
                Task { await export() }
            } label: {
                if isExporting {
                    Text("Exporting…")
                } else {
                    Text("Export & Save")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(GlassStyle.ink)
            .keyboardShortcut("e", modifiers: .command)
            .disabled(isExporting || clips.isEmpty)
        }
        .padding(12)
        .background(EditorTheme.panelBackground)
    }

    // MARK: Setup

    private func setup() {
        Task {
            var url = item.fileURL
            if !MediaRepair.isPlayable(url), let fixed = MediaRepair.repairIfNeeded(url) {
                url = fixed
            }
            let asset = AVURLAsset(url: url)
            var d = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            var vsize: CGSize = .zero
            if !(d.isFinite && d > 0), let tracks = try? await asset.loadTracks(withMediaType: .video),
               let track = tracks.first,
               let td = try? await track.load(.timeRange) {
                d = CMTimeGetSeconds(td.duration)
            }
            if let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
                vsize = (try? await track.load(.naturalSize)) ?? .zero
            }
            let dur = (d.isFinite && d > 0) ? d : 0
            await MainActor.run {
                duration = dur
                videoSize = vsize
                let clip = TimelineClip(url: url, duration: max(dur, VideoTimelineMath.minClipDuration))
                clips = [clip]
                selectedClipID = clip.id
                if dur <= 0.05 {
                    statusMessage = "This file has no playable duration. Re-record — the recorder was just hardened for long clips."
                }
                rebuildPreviewPlayer()
                player?.play()
            }
        }
    }

    private func teardown() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player?.pause()
        if isRecordingVO { stopVoiceover() }
    }

    private func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), max(timelineDuration, 0.01))
        let t = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    /// Preview the edited timeline (trim / split / order), not just the raw file.
    private func rebuildPreviewPlayer() {
        guard let comp = try? makeComposition() else {
            if player == nil, let url = clips.first?.url ?? Optional(item.fileURL) {
                attachPlayer(AVPlayer(url: url))
            }
            return
        }
        attachPlayer(AVPlayer(playerItem: AVPlayerItem(asset: comp)))
    }

    private func attachPlayer(_ p: AVPlayer) {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        player?.pause()
        player = p
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            let seconds = CMTimeGetSeconds(time)
            Task { @MainActor in
                currentTime = seconds
            }
        }
    }

    private func makeComposition() throws -> AVMutableComposition {
        let composition = AVMutableComposition()
        let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        for clip in clips {
            let asset = AVURLAsset(url: clip.url)
            let start = CMTime(seconds: clip.inPoint, preferredTimescale: 600)
            let end = CMTime(seconds: clip.outPoint, preferredTimescale: 600)
            let range = CMTimeRange(start: start, end: end)
            if range.duration.seconds <= 0 { continue }
            if let vt = asset.tracks(withMediaType: .video).first, let compVideo {
                try? compVideo.insertTimeRange(range, of: vt, at: cursor)
            }
            if let at = asset.tracks(withMediaType: .audio).first, let compAudio {
                try? compAudio.insertTimeRange(range, of: at, at: cursor)
            }
            cursor = CMTimeAdd(cursor, range.duration)
        }
        if cursor <= .zero {
            throw CaptureError.recordingFailed("Nothing to compose — clip has no playable media.")
        }
        return composition
    }

    // MARK: Clip ops

    private func updateSelectedClip(_ body: (inout TimelineClip) -> Void) {
        guard let id = selectedClipID, let idx = clips.firstIndex(where: { $0.id == id }) else { return }
        body(&clips[idx])
    }

    private func splitAtPlayhead() {
        guard let clip = selectedClip, let idx = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        // Map composition playhead → local source time when possible
        let usable = clips.map(\.usableDuration)
        let inns = clips.map(\.inPoint)
        let local: Double
        if let mapped = VideoTimelineMath.mapCompositionTime(currentTime, usableDurations: usable, inPoints: inns),
           mapped.clipIndex == idx {
            local = mapped.localTime
        } else {
            local = currentTime
        }
        guard let parts = VideoTimelineMath.split(
            inPoint: clip.inPoint,
            outPoint: clip.outPoint,
            duration: clip.duration,
            at: local
        ) else {
            statusMessage = "Move playhead inside the clip to split"
            return
        }
        let leftClip = TimelineClip(
            url: clip.url,
            name: clip.name + " (A)",
            inPoint: parts.left.inPoint,
            outPoint: parts.left.outPoint,
            duration: clip.duration
        )
        let rightClip = TimelineClip(
            url: clip.url,
            name: clip.name + " (B)",
            inPoint: parts.right.inPoint,
            outPoint: parts.right.outPoint,
            duration: clip.duration
        )
        clips.remove(at: idx)
        clips.insert(contentsOf: [leftClip, rightClip], at: idx)
        selectedClipID = rightClip.id
        statusMessage = "Split at \(format(local))"
        rebuildPreviewPlayer()
    }

    private func deleteSelectedClip() {
        guard let id = selectedClipID else { return }
        clips.removeAll { $0.id == id }
        selectedClipID = clips.first?.id
        rebuildPreviewPlayer()
    }

    private func moveClip(_ id: UUID, dir: Int) {
        guard let idx = clips.firstIndex(where: { $0.id == id }) else { return }
        let newIdx = idx + dir
        guard clips.indices.contains(newIdx) else { return }
        clips.swapAt(idx, newIdx)
        rebuildPreviewPlayer()
    }

    private func addClipsFromPicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .png, .jpeg, .heic, .tiff, .image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            Task { await importURLs(panel.urls) }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        Task {
            let urls = await DropImport.urls(from: providers)
            await importURLs(urls)
        }
        return true
    }

    private func importURLs(_ urls: [URL]) async {
        for url in urls {
            if DropImport.isAudio(url) {
                await MainActor.run {
                    voiceoverURL = url
                    includeVoiceover = true
                    statusMessage = "Audio attached as voiceover"
                }
                continue
            }
            if DropImport.isImage(url) {
                do {
                    statusMessage = "Stitching still…"
                    let videoURL = try await StillClipFactory.makeVideo(from: url, durationSeconds: stillDuration)
                    let clip = TimelineClip(
                        url: videoURL,
                        name: "Still · \(url.lastPathComponent)",
                        duration: stillDuration
                    )
                    await MainActor.run {
                        clips.append(clip)
                        selectedClipID = clip.id
                        statusMessage = "Added still \(url.lastPathComponent) (\(String(format: "%.1f", stillDuration))s)"
                        rebuildPreviewPlayer()
                    }
                } catch {
                    await MainActor.run { statusMessage = "Still import failed: \(error.localizedDescription)" }
                }
                continue
            }
            // Video
            let asset = AVURLAsset(url: url)
            let d = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            let dur = d.isFinite ? d : 0
            let clip = TimelineClip(url: url, duration: max(dur, 0.1))
            await MainActor.run {
                clips.append(clip)
                selectedClipID = clip.id
                statusMessage = "Added \(url.lastPathComponent)"
                rebuildPreviewPlayer()
            }
        }
    }

    // MARK: Captions

    private func autoCaption() async {
        isTranscribing = true
        statusMessage = "Transcribing with on-device Speech…"
        defer { isTranscribing = false }
        do {
            // Prefer primary source file for transcription
            let url = clips.first?.url ?? item.fileURL
            let caps = try await AIAssist.transcribeCaptions(videoURL: url)
            await MainActor.run {
                captions = caps
                scriptDraft = AIAssist.draftVoiceoverScript(from: caps)
                statusMessage = "Added \(caps.count) caption segments"
            }
        } catch {
            await MainActor.run { statusMessage = error.localizedDescription }
        }
    }

    // MARK: Voiceover

    private func toggleVoiceover() {
        if isRecordingVO {
            stopVoiceover()
        } else {
            startVoiceover()
        }
    }

    private func startVoiceover() {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ss-vo-\(UUID().uuidString).m4a")
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            // macOS AVAudioRecorder works with file URL without AVAudioSession
            let rec = try AVAudioRecorder(url: url, settings: settings)
            rec.prepareToRecord()
            rec.record()
            audioRecorder = rec
            isRecordingVO = true
            statusMessage = "Recording voiceover…"
        } catch {
            statusMessage = "Mic record failed: \(error.localizedDescription)"
        }
    }

    private func stopVoiceover() {
        audioRecorder?.stop()
        if let url = audioRecorder?.url {
            voiceoverURL = url
            includeVoiceover = true
            statusMessage = "Voiceover saved"
        }
        audioRecorder = nil
        isRecordingVO = false
    }

    // MARK: Export

    private func export() async {
        isExporting = true
        statusMessage = "Exporting…"
        defer { isExporting = false }

        do {
            let composition = try makeComposition()

            if includeVoiceover, let vo = voiceoverURL {
                let voAsset = AVURLAsset(url: vo)
                if let voTrack = try await voAsset.loadTracks(withMediaType: .audio).first,
                   let mixTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    let voDur = try await voAsset.load(.duration)
                    let range = CMTimeRange(start: .zero, duration: voDur)
                    try? mixTrack.insertTimeRange(range, of: voTrack, at: .zero)
                }
            }

            let outDir = AppSettings.shared.videoDirectory
            let outURL = outDir.appendingPathComponent(
                ScreenshotCapture.timestampedName(prefix: "Recording_edited", ext: "mp4")
            )
            if FileManager.default.fileExists(atPath: outURL.path) {
                try FileManager.default.removeItem(at: outURL)
            }

            let burnCaptions = includeCaptionsInExport && !captions.isEmpty
            let needsOverlay = burnCaptions || !overlays.isEmpty
            let hasRedaction = !redactionRegions.isEmpty

            var videoComp: AVMutableVideoComposition?
            if hasRedaction {
                // Region Redact: apply CIFilters per frame via applyingCIFiltersWithHandler.
                // Note: this is mutually exclusive with CALayer overlays; redaction takes precedence.
                videoComp = redactedVideoComposition(composition: composition)
            } else if needsOverlay {
                let vc = AVMutableVideoComposition(propertiesOf: composition)
                if vc.renderSize.width < 2 || vc.renderSize.height < 2 {
                    if let track = composition.tracks(withMediaType: .video).first {
                        vc.renderSize = track.naturalSize
                        vc.frameDuration = CMTime(value: 1, timescale: 30)
                    }
                }
                applyOverlays(to: vc, composition: composition)
                videoComp = vc
            }

            let preset = AVAssetExportPresetHighestQuality
            guard let export = AVAssetExportSession(asset: composition, presetName: preset) else {
                statusMessage = "Export session failed"
                return
            }
            export.outputURL = outURL
            export.outputFileType = .mp4
            export.shouldOptimizeForNetworkUse = true
            if let videoComp {
                export.videoComposition = videoComp
            }

            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                export.exportAsynchronously { cont.resume() }
            }
            if export.status != .completed {
                throw export.error ?? CaptureError.recordingFailed("Export failed (\(export.status.rawValue))")
            }

            await MainActor.run {
                statusMessage = "Exported \(outURL.lastPathComponent)"
                onSave(outURL)
            }
        } catch {
            await MainActor.run { statusMessage = error.localizedDescription }
        }
    }

    private func applyOverlays(to videoComp: AVMutableVideoComposition, composition: AVComposition) {
        let size = videoComp.renderSize
        let parent = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        parent.isGeometryFlipped = true
        let videoLayer = CALayer()
        videoLayer.frame = parent.bounds
        parent.addSublayer(videoLayer)

        func addTextBox(
            _ text: String,
            start: Double,
            duration: Double,
            yFactor: CGFloat,
            fontSize: CGFloat,
            textColor: NSColor,
            boxColor: NSColor?,
            showBox: Bool
        ) {
            let boxH = max(48, fontSize * 1.6)
            let frame = CGRect(x: 40, y: size.height * yFactor, width: size.width - 80, height: boxH)

            if showBox, let boxColor {
                let box = CALayer()
                box.backgroundColor = boxColor.cgColor
                box.cornerRadius = 10
                box.frame = frame
                box.opacity = 0
                let appear = CABasicAnimation(keyPath: "opacity")
                appear.fromValue = 0
                appear.toValue = 1
                appear.beginTime = AVCoreAnimationBeginTimeAtZero + start
                appear.duration = 0.12
                appear.fillMode = .forwards
                appear.isRemovedOnCompletion = false
                box.add(appear, forKey: "in")
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                fade.beginTime = AVCoreAnimationBeginTimeAtZero + start + duration
                fade.duration = 0.18
                fade.fillMode = .forwards
                fade.isRemovedOnCompletion = false
                box.add(fade, forKey: "out")
                parent.addSublayer(box)
            }

            let textLayer = CATextLayer()
            textLayer.string = text
            textLayer.font = NSFont.boldSystemFont(ofSize: fontSize)
            textLayer.fontSize = fontSize
            textLayer.foregroundColor = textColor.cgColor
            textLayer.alignmentMode = .center
            textLayer.contentsScale = 2
            textLayer.frame = frame.insetBy(dx: 12, dy: 6)
            textLayer.opacity = 0
            textLayer.shadowOpacity = showBox ? 0 : 0.85
            textLayer.shadowRadius = 4

            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0
            appear.toValue = 1
            appear.beginTime = AVCoreAnimationBeginTimeAtZero + start
            appear.duration = 0.12
            appear.fillMode = .forwards
            appear.isRemovedOnCompletion = false
            textLayer.add(appear, forKey: "in")

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.beginTime = AVCoreAnimationBeginTimeAtZero + start + duration
            fade.duration = 0.18
            fade.fillMode = .forwards
            fade.isRemovedOnCompletion = false
            textLayer.add(fade, forKey: "out")
            parent.addSublayer(textLayer)
        }

        if includeCaptionsInExport {
            for cap in captions {
                addTextBox(
                    cap.text,
                    start: cap.start,
                    duration: max(0.4, cap.end - cap.start),
                    yFactor: 0.10,
                    fontSize: 34,
                    textColor: .white,
                    boxColor: NSColor.black.withAlphaComponent(0.7),
                    showBox: true
                )
            }
        }
        for ov in overlays {
            let y: CGFloat = ov.position == .top ? 0.72 : (ov.position == .center ? 0.42 : 0.12)
            addTextBox(
                ov.text,
                start: ov.start,
                duration: ov.duration,
                yFactor: y,
                fontSize: ov.fontSize,
                textColor: NSColor(ov.textColor),
                boxColor: NSColor(ov.boxFill),
                showBox: ov.showBox
            )
        }

        videoComp.animationTool = AVVideoCompositionCoreAnimationTool(
            postProcessingAsVideoLayer: videoLayer,
            in: parent
        )
    }

    // MARK: Pro Tools

    private func proToolIcon(_ tool: FFmpegProTool) -> String {
        switch tool {
        case .stitch: return "arrow.merge"
        case .blur: return "circle.dashed"
        case .trim: return "scissors"
        case .compress: return "arrow.down.circle"
        case .convert: return "arrow.triangle.branch"
        case .watermark: return "text.badge.plus"
        }
    }

    private func runProTool(_ tool: FFmpegProTool) async {
        guard billing.hasProTools else {
            showingProToolsPaywall = true
            return
        }
        let input = clips.first?.url ?? item.fileURL

        isExporting = true
        proToolStatus = "Running \(tool.title)…"
        proToolProgress = 0
        proToolResult = nil
        defer { isExporting = false }

        do {
            let outDir = AppSettings.shared.videoDirectory
            let outURL = outDir.appendingPathComponent(
                "ss-pro-\(tool.rawValue)-\(UUID().uuidString).mp4"
            )
            let request = FFmpegProToolRequest(
                inputURLs: [input],
                outputURL: outURL
            )
            let result = try await FFmpegProTools.shared.run(tool, request: request) { p in
                Task { @MainActor in
                    proToolProgress = p
                }
            }
            await MainActor.run {
                proToolResult = result
                proToolStatus = "\(tool.title) complete"
                proToolProgress = 0
                statusMessage = "Pro Tool exported \(result.outputURL.lastPathComponent)"
            }
        } catch {
            await MainActor.run {
                proToolStatus = "Failed: \(error.localizedDescription)"
                statusMessage = proToolStatus
            }
        }
    }

    private func format(_ t: Double) -> String {
        guard t.isFinite else { return "0:00" }
        let s = Int(t.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// MARK: - Redaction canvas overlay

/// Transparent overlay on the video preview for drawing redaction rectangles.
/// Coordinates are normalized 0..1 (origin top-left) so they map to any output resolution.
struct RedactionCanvas: View {
    @Binding var regions: [RedactionRegion]
    var draftRect: CGRect?
    @Binding var dragStart: CGPoint?
    var videoSize: CGSize
    var onDragEnd: (CGRect) -> Void

    var body: some View {
        Canvas { ctx, size in
            // Draw existing regions
            for region in regions {
                let r = normalizedToView(region.rect, in: size)
                ctx.fill(Path(r), with: .color(.red.opacity(0.35)))
                ctx.stroke(Path(r), with: .color(.red), lineWidth: 2)
                let label = regionKindLabel(region.kind)
                ctx.draw(
                    Text(label).font(.caption2.weight(.bold)).foregroundColor(.white),
                    at: r.origin,
                    anchor: .topLeading
                )
            }
            // Draw in-progress drag rect
            if let draft = draftRect, draft.width > 0, draft.height > 0 {
                let r = normalizedToView(draft, in: size)
                ctx.fill(Path(r), with: .color(.red.opacity(0.15)))
                ctx.stroke(Path(r), with: .color(.red), lineWidth: 2)
            }
        }
        .allowsHitTesting(false)
    }

    private func normalizedToView(_ rect: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: rect.origin.x * size.width, y: rect.origin.y * size.height,
               width: rect.size.width * size.width, height: rect.size.height * size.height)
    }

    private func regionKindLabel(_ kind: RedactionRegion.Kind) -> String {
        switch kind {
        case .blur(let s): return "Blur \(Int(s * 100))%"
        case .solid: return "Solid"
        }
    }
}

// MARK: - Pro Tools paywall

struct ProToolsPaywallView: View {
    @ObservedObject private var billing = BillingStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "star.fill")
                    .foregroundStyle(GlassStyle.lilac)
                Text("Pro Tools")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(GlassStyle.ink)
                Spacer()
            }

            Text("Unlock ffmpeg-powered Pro Tools in Video Studio.")
                .foregroundStyle(GlassStyle.muted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 8) {
                proToolRow("Stitch Clips", "Concatenate N clips with scale/pad and optional crossfade.")
                proToolRow("Blur Regions", "Post-record blur or solid-box redaction on any video file.")
                proToolRow("Trim", "Fast stream-copy trim or exact re-encode trim.")
                proToolRow("Compress", "CRF or bitrate-constrained compression with optional target file size.")
                proToolRow("Convert", "MP4 (H.264 VideoToolbox + AAC) or GIF (palettegen/paletteuse).")
                proToolRow("Watermark", "Text (drawtext) or PNG image (overlay) watermark.")
            }

            HStack(alignment: .top, spacing: 10) {
                planButton(.premium)
                selfHostButton
            }

            if !billing.lastMessage.isEmpty {
                Text(billing.lastMessage)
                    .font(.caption)
                    .foregroundStyle(GlassStyle.muted)
            }

            HStack {
                Button("Refresh") { Task { await billing.refreshEntitlement() } }
                    .disabled(billing.isBusy)
                Button("Account") { Task { await billing.openPortal() } }
                Spacer()
                Button("Cancel") { dismiss() }
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
    }

    private func proToolRow(_ title: String, _ blurb: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "star.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text("·").font(.caption).foregroundStyle(.secondary)
            Text(blurb).font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
    }

    private func planButton(_ plan: BillingPlan) -> some View {
        Button {
            Task { await billing.startCheckout(plan: plan) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.displayName).font(.headline)
                Text("\(plan.monthlyPriceUSD)/month")
                    .font(.subheadline.weight(.semibold))
                Text(plan.blurb).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .buttonStyle(.bordered)
    }

    private var selfHostButton: some View {
        Button {
            billing.openSelfHost()
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free & open source").font(.headline)
                Text("$0 · Self-host")
                    .font(.subheadline.weight(.semibold))
                Text("Build from source under the MIT License").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .buttonStyle(.bordered)
    }
}
