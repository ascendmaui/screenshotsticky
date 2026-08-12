import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers
import AVKit

// MARK: - Models

struct TimelineClip: Identifiable, Equatable {
    let id: UUID
    var url: URL
    var name: String
    var inPoint: Double
    var outPoint: Double
    var duration: Double

    var usableDuration: Double { max(0.05, outPoint - inPoint) }

    init(id: UUID = UUID(), url: URL, name: String? = nil, inPoint: Double = 0, outPoint: Double? = nil, duration: Double) {
        self.id = id
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.inPoint = inPoint
        self.outPoint = outPoint ?? duration
        self.duration = duration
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

struct VideoEditorView: View {
    let item: CaptureItem
    var onSave: (URL) -> Void
    var onCancel: () -> Void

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
        .background(StudioTheme.bg)
        .preferredColorScheme(.dark)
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

    // MARK: Top

    private var topBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 13, weight: .semibold))
            Text("ScreenshotSticky")
                .font(.system(size: 13, weight: .semibold))
            if isExporting || isTranscribing {
                ProgressView().controlSize(.small)
            }
            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Spacer()
            Image(systemName: "checkmark.shield")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.7))
            Text("Captions:")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            Button {
                Task { await export() }
            } label: {
                Text(isExporting ? "Exporting…" : "Export")
                    .font(.system(size: 13, weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(StudioTheme.export))
                    .foregroundStyle(.white)
            }
            .disabled(isExporting || clips.isEmpty)
            .help("Export ⌘E")
        }
        .foregroundStyle(.white)
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(StudioTheme.panel)
    }

    // MARK: Preview

    private var preview: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black.opacity(0.92)
                if let player {
                    SafeVideoPlayerView(player: player)
                } else {
                    ProgressView("Loading…").tint(.white)
                }
                Text("ScreenshotSticky Studio")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                            )
                    )
                    .allowsHitTesting(false)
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
            .frame(height: 320)

            HStack(spacing: 18) {
                Button { seek(to: 0) } label: { Image(systemName: "backward.end.fill") }
                Button { seek(to: max(0, currentTime - 1)) } label: { Image(systemName: "gobackward") }
                Button { togglePlay() } label: {
                    Image(systemName: player?.timeControlStatus == .playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                }
                Button { seek(to: min(timelineDuration, currentTime + 1)) } label: { Image(systemName: "goforward") }
                Button { seek(to: timelineDuration) } label: { Image(systemName: "forward.end.fill") }
                Button { showShortcuts = true } label: { Image(systemName: "arrow.clockwise") }
                Button(action: toggleVoiceover) {
                    Image(systemName: isRecordingVO ? "mic.fill" : "mic")
                        .foregroundStyle(isRecordingVO ? Color.red : Color.white)
                }
                Spacer()
                Text("\(format(currentTime)) / \(format(timelineDuration))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
            .foregroundStyle(.white)
            .buttonStyle(.borderless)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(StudioTheme.panel)
        }
    }

    // MARK: Timeline

    private var timeline: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ScreenshotSticky").font(.subheadline.weight(.semibold))
                Spacer()
                Button { addClipsFromPicker() } label: { Label("Add Clip", systemImage: "plus") }
                Button { splitAtPlayhead() } label: { Label("Split", systemImage: "scissors") }
                Button(role: .destructive) { deleteSelectedClip() } label: { Label("Delete", systemImage: "trash") }
                    .disabled(selectedClipID == nil)
            }
            .foregroundStyle(.white)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(.white)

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
        .background(StudioTheme.panel)
        .foregroundStyle(.white)
    }

    private func clipBlock(_ clip: TimelineClip) -> some View {
        let selected = clip.id == selectedClipID
        let width = max(64, CGFloat(clip.usableDuration) * 36)
        let palette = [StudioTheme.clipPurple, StudioTheme.clipPink, StudioTheme.clipBlue, StudioTheme.clipTeal]
        let idx = clip.id.uuidString.utf8.reduce(0) { ($0 + Int($1)) % palette.count }
        let color = palette[idx]
        return VStack(alignment: .leading, spacing: 4) {
            Text(clip.name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
            Text(format(clip.usableDuration))
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(8)
        .frame(width: width, height: 56, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? color : color.opacity(0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(selected ? Color.white : Color.white.opacity(0.15), lineWidth: selected ? 2 : 1)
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

                EditorSectionHeader(title: "AI Captions")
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

                EditorSectionHeader(title: "Overlays")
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
        .background(StudioTheme.panel)
        .foregroundStyle(.white)
    }

    private var bottomBar: some View {
        HStack {
            Text("Drop tiles here · Space play · S split · T text · ⌘E export · ⌘/ keys")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
            Spacer()
            Button("Cancel", action: onCancel)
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
            .tint(StudioTheme.export)
            .keyboardShortcut("e", modifiers: .command)
            .disabled(isExporting || clips.isEmpty)
        }
        .padding(12)
        .background(StudioTheme.panel)
        .foregroundStyle(.white.opacity(0.85))
    }

    private func setup() {
        Task {
            let asset = AVURLAsset(url: item.fileURL)
            let d = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
            let dur = d.isFinite ? d : 0
            await MainActor.run {
                duration = dur
                let clip = TimelineClip(url: item.fileURL, duration: dur)
                clips = [clip]
                selectedClipID = clip.id
                let p = AVPlayer(url: item.fileURL)
                player = p
                let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
                timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
                    currentTime = CMTimeGetSeconds(time)
                }
                p.play()
            }
        }
    }

    private func teardown() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        player?.pause()
        if isRecordingVO { stopVoiceover() }
    }

    private func seek(to seconds: Double) {
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        player?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = seconds
    }

    // MARK: Clip ops

    private func updateSelectedClip(_ body: (inout TimelineClip) -> Void) {
        guard let id = selectedClipID, let idx = clips.firstIndex(where: { $0.id == id }) else { return }
        body(&clips[idx])
    }

    private func splitAtPlayhead() {
        // Split currently playing source at currentTime relative to composition is complex;
        // split selected clip around its local timeline using currentTime as global approx when single clip.
        guard let clip = selectedClip, let idx = clips.firstIndex(where: { $0.id == clip.id }) else { return }
        // Map composition time to local if only using first clip continuously — simplified: use player time as local when single clip
        let local = currentTime
        guard local > clip.inPoint + 0.1, local < clip.outPoint - 0.1 else {
            statusMessage = "Move playhead inside the clip to split"
            return
        }
        let leftClip = TimelineClip(url: clip.url, name: clip.name + " (A)", inPoint: clip.inPoint, outPoint: local, duration: clip.duration)
        let rightClip = TimelineClip(url: clip.url, name: clip.name + " (B)", inPoint: local, outPoint: clip.outPoint, duration: clip.duration)
        clips.remove(at: idx)
        clips.insert(contentsOf: [leftClip, rightClip], at: idx)
        selectedClipID = rightClip.id
        statusMessage = "Split at \(format(local))"
    }

    private func deleteSelectedClip() {
        guard let id = selectedClipID else { return }
        clips.removeAll { $0.id == id }
        selectedClipID = clips.first?.id
    }

    private func moveClip(_ id: UUID, dir: Int) {
        guard let idx = clips.firstIndex(where: { $0.id == id }) else { return }
        let newIdx = idx + dir
        guard clips.indices.contains(newIdx) else { return }
        clips.swapAt(idx, newIdx)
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
            let composition = AVMutableComposition()
            guard
                let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else {
                statusMessage = "Could not create composition"
                return
            }

            var cursor = CMTime.zero
            for clip in clips {
                let asset = AVURLAsset(url: clip.url)
                let start = CMTime(seconds: clip.inPoint, preferredTimescale: 600)
                let end = CMTime(seconds: clip.outPoint, preferredTimescale: 600)
                let range = CMTimeRange(start: start, end: end)
                let vTracks = try await asset.loadTracks(withMediaType: .video)
                let aTracks = try await asset.loadTracks(withMediaType: .audio)
                if let vt = vTracks.first {
                    try compVideo.insertTimeRange(range, of: vt, at: cursor)
                }
                if let at = aTracks.first {
                    try compAudio.insertTimeRange(range, of: at, at: cursor)
                }
                cursor = cursor + range.duration
            }

            // Mix voiceover at composition start (or playhead 0) as additional audio track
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

            // Video composition for captions / overlays
            let videoComp = AVMutableVideoComposition(propertiesOf: composition)
            let needsOverlay = includeCaptionsInExport && (!captions.isEmpty || !overlays.isEmpty)
            if needsOverlay {
                applyOverlays(to: videoComp, composition: composition)
            }

            guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                statusMessage = "Export session failed"
                return
            }
            export.outputURL = outURL
            export.outputFileType = .mp4
            if needsOverlay {
                export.videoComposition = videoComp
            }

            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                export.exportAsynchronously { cont.resume() }
            }
            if export.status != .completed {
                throw export.error ?? CaptureError.recordingFailed("Export failed")
            }

            await MainActor.run {
                statusMessage = "Exported"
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

    private func format(_ t: Double) -> String {
        guard t.isFinite else { return "0:00" }
        let s = Int(t.rounded(.down))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

// Fix TimelineClip mutation - id was let but we tried reassignment; already using new inits for split.
// Need TimelineClip to allow id in memberwise - already has id: UUID = UUID()
