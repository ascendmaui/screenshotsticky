import SwiftUI
import AVFoundation
import AppKit
import UniformTypeIdentifiers

struct VideoEditorView: View {
    let item: CaptureItem
    var onSave: (URL) -> Void
    var onCancel: () -> Void

    @State private var player: AVPlayer?
    @State private var duration: Double = 0
    @State private var trimStart: Double = 0
    @State private var trimEnd: Double = 0
    @State private var currentTime: Double = 0
    @State private var splitPoints: [Double] = []
    @State private var appendURLs: [URL] = []
    @State private var overlayText = ""
    @State private var overlayTime: Double = 0
    @State private var isExporting = false
    @State private var statusMessage = ""
    @State private var timeObserver: Any?

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            if let player {
                SafeVideoPlayerView(player: player)
                    .frame(maxWidth: .infinity)
                    .frame(height: 380)
            } else {
                ProgressView("Loading video…")
                    .frame(maxWidth: .infinity, maxHeight: 380)
            }
            Divider()
            controls
            Divider()
            bottomBar
        }
        .onAppear { setup() }
        .onDisappear { teardown() }
    }

    private var toolbar: some View {
        HStack {
            Label("Video Editor", systemImage: "film")
                .font(.headline)
            Spacer()
            if isExporting {
                ProgressView().controlSize(.small)
                Text("Exporting…").font(.caption).foregroundStyle(.secondary)
            } else if !statusMessage.isEmpty {
                Text(statusMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Timeline / trim
            VStack(alignment: .leading, spacing: 6) {
                Text("Trim").font(.subheadline.weight(.semibold))
                HStack {
                    Text(format(trimStart)).monospacedDigit().font(.caption)
                    Slider(value: $trimStart, in: 0...max(trimEnd, 0.1))
                        .onChange(of: trimStart) { _, v in
                            if v > trimEnd { trimStart = trimEnd }
                            seek(to: v)
                        }
                    Text(format(trimEnd)).monospacedDigit().font(.caption)
                }
                HStack {
                    Text("End")
                    Slider(value: $trimEnd, in: max(trimStart, 0.1)...max(duration, 0.2))
                        .onChange(of: trimEnd) { _, v in
                            if v < trimStart { trimEnd = trimStart }
                        }
                }
                Text("Playhead: \(format(currentTime)) / \(format(duration))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // Split
            HStack {
                Button("Add Split at Playhead") {
                    let t = currentTime
                    if t > trimStart && t < trimEnd, !splitPoints.contains(where: { abs($0 - t) < 0.05 }) {
                        splitPoints.append(t)
                        splitPoints.sort()
                    }
                }
                if !splitPoints.isEmpty {
                    Text("Splits: " + splitPoints.map { format($0) }.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Clear Splits") { splitPoints.removeAll() }
                }
            }

            // Append clips
            HStack {
                Button("Append Clip…") { pickAppendClip() }
                if !appendURLs.isEmpty {
                    Text("+\(appendURLs.count) clip(s)")
                        .font(.caption)
                    Button("Clear") { appendURLs.removeAll() }
                }
                Spacer()
            }

            // Text overlay
            VStack(alignment: .leading, spacing: 6) {
                Text("Text Overlay").font(.subheadline.weight(.semibold))
                HStack {
                    TextField("Text on video", text: $overlayText)
                        .textFieldStyle(.roundedBorder)
                    Text("at")
                    Slider(value: $overlayTime, in: 0...max(duration, 0.1))
                        .frame(width: 160)
                    Text(format(overlayTime)).monospacedDigit().font(.caption)
                }
            }
        }
        .padding(14)
    }

    private var bottomBar: some View {
        HStack {
            Text("Trim, split export (keeps first segment), append clips, optional text burn-in.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("Cancel", action: onCancel)
            Button("Export & Save") {
                Task { await export() }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isExporting)
        }
        .padding(12)
    }

    private func setup() {
        let p = AVPlayer(url: item.fileURL)
        player = p
        let asset = AVURLAsset(url: item.fileURL)
        Task {
            let d = try? await asset.load(.duration)
            let seconds = d.map { CMTimeGetSeconds($0) } ?? 0
            await MainActor.run {
                duration = seconds.isFinite ? seconds : 0
                trimStart = 0
                trimEnd = duration
                overlayTime = 0
            }
        }
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { time in
            currentTime = CMTimeGetSeconds(time)
        }
        p.play()
    }

    private func teardown() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        player?.pause()
    }

    private func seek(to seconds: Double) {
        let t = CMTime(seconds: seconds, preferredTimescale: 600)
        player?.seek(to: t, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func pickAppendClip() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK {
            appendURLs.append(contentsOf: panel.urls)
        }
    }

    private func export() async {
        isExporting = true
        statusMessage = ""
        defer { isExporting = false }

        do {
            let outDir = AppSettings.shared.videoDirectory
            let outURL = outDir.appendingPathComponent(
                ScreenshotCapture.timestampedName(prefix: "Recording_edited", ext: "mp4")
            )

            // Build composition: trimmed primary (+ optional first segment only if splits), then appends
            let composition = AVMutableComposition()
            guard
                let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                let compAudio = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else {
                statusMessage = "Could not create composition"
                return
            }

            var cursor = CMTime.zero

            // Primary clip range: if splits exist, export first segment (trimStart → first split)
            let primaryEnd = splitPoints.first ?? trimEnd
            let start = CMTime(seconds: trimStart, preferredTimescale: 600)
            let end = CMTime(seconds: min(primaryEnd, trimEnd), preferredTimescale: 600)
            let primaryRange = CMTimeRange(start: start, end: end)

            let primary = AVURLAsset(url: item.fileURL)
            try await insert(asset: primary, range: primaryRange, into: compVideo, audio: compAudio, at: &cursor)

            for url in appendURLs {
                let asset = AVURLAsset(url: url)
                let d = try await asset.load(.duration)
                let range = CMTimeRange(start: .zero, duration: d)
                try await insert(asset: asset, range: range, into: compVideo, audio: compAudio, at: &cursor)
            }

            // Optional text overlay via Core Animation tool
            let videoComp = AVMutableVideoComposition(propertiesOf: composition)
            if !overlayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                applyTextOverlay(to: videoComp, composition: composition, text: overlayText, at: overlayTime)
            }

            if FileManager.default.fileExists(atPath: outURL.path) {
                try FileManager.default.removeItem(at: outURL)
            }

            guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                statusMessage = "Export session failed"
                return
            }
            export.outputURL = outURL
            export.outputFileType = .mp4
            if !overlayText.isEmpty {
                export.videoComposition = videoComp
            }
            // Prefer modern export API when available
            if #available(macOS 15.0, *) {
                do {
                    try await export.export(to: outURL, as: .mp4)
                } catch {
                    // Fall through to legacy if needed
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        export.exportAsynchronously { cont.resume() }
                    }
                    if export.status != .completed {
                        throw export.error ?? CaptureError.recordingFailed("Export failed")
                    }
                }
            } else {
                await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                    export.exportAsynchronously { cont.resume() }
                }
                if export.status != .completed {
                    throw export.error ?? CaptureError.recordingFailed("Export failed")
                }
            }

            // If modern API wrote elsewhere inconsistently, ensure file exists
            if !FileManager.default.fileExists(atPath: outURL.path), let alt = export.outputURL {
                onSave(alt)
            } else {
                onSave(outURL)
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func insert(
        asset: AVURLAsset,
        range: CMTimeRange,
        into video: AVMutableCompositionTrack,
        audio: AVMutableCompositionTrack,
        at cursor: inout CMTime
    ) async throws {
        let vTracks = try await asset.loadTracks(withMediaType: .video)
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        if let vt = vTracks.first {
            try video.insertTimeRange(range, of: vt, at: cursor)
        }
        if let at = aTracks.first {
            try audio.insertTimeRange(range, of: at, at: cursor)
        }
        cursor = cursor + range.duration
    }

    private func applyTextOverlay(to videoComp: AVMutableVideoComposition, composition: AVComposition, text: String, at seconds: Double) {
        let size = videoComp.renderSize
        let parent = CALayer()
        parent.frame = CGRect(origin: .zero, size: size)
        parent.isGeometryFlipped = true

        let videoLayer = CALayer()
        videoLayer.frame = parent.bounds
        parent.addSublayer(videoLayer)

        let textLayer = CATextLayer()
        textLayer.string = text
        textLayer.font = NSFont.boldSystemFont(ofSize: 48)
        textLayer.fontSize = 48
        textLayer.foregroundColor = NSColor.white.cgColor
        textLayer.alignmentMode = .center
        textLayer.contentsScale = 2
        textLayer.frame = CGRect(x: 40, y: size.height * 0.12, width: size.width - 80, height: 80)
        textLayer.opacity = 0

        let appear = CABasicAnimation(keyPath: "opacity")
        appear.fromValue = 0
        appear.toValue = 1
        appear.beginTime = AVCoreAnimationBeginTimeAtZero + seconds
        appear.duration = 0.25
        appear.fillMode = .forwards
        appear.isRemovedOnCompletion = false
        textLayer.add(appear, forKey: "appear")

        let hold = CABasicAnimation(keyPath: "opacity")
        hold.fromValue = 1
        hold.toValue = 0
        hold.beginTime = AVCoreAnimationBeginTimeAtZero + seconds + 2.5
        hold.duration = 0.35
        hold.fillMode = .forwards
        hold.isRemovedOnCompletion = false
        textLayer.add(hold, forKey: "fade")

        parent.addSublayer(textLayer)

        let tool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: videoLayer, in: parent)
        videoComp.animationTool = tool
    }

    private func format(_ t: Double) -> String {
        guard t.isFinite else { return "0:00" }
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
