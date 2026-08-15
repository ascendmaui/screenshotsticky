import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit
import VideoToolbox

/// Full-screen / region recorder with system audio via ScreenCaptureKit.
/// Writes fragmented MP4 so a mid-stream encoder glitch still leaves a playable file.
@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    static let shared = ScreenRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var lastStatus: String = ""

    private var stream: SCStream?
    private var outputURL: URL?
    private var durationTimer: Timer?
    private var recordingStartedAt: Date?
    private var pendingRegion: CGRect?

    private let sampleQueue = DispatchQueue(label: "com.screenshotsticky.recorder.samples", qos: .userInitiated)

    private final class WriterState: @unchecked Sendable {
        var writer: AVAssetWriter?
        var videoInput: AVAssetWriterInput?
        var audioInput: AVAssetWriterInput?
        var adaptor: AVAssetWriterInputPixelBufferAdaptor?
        var sessionStarted = false
        var basePTS = CMTime.invalid
        var frameCount: Int64 = 0
        var audioCount: Int64 = 0
        var audioFailCount: Int = 0
        var lastVideoPTS = CMTime.zero

        func clear() {
            writer = nil
            videoInput = nil
            audioInput = nil
            adaptor = nil
            sessionStarted = false
            basePTS = .invalid
            audioFailCount = 0
        }
    }

    private let state = WriterState()

    private override init() {
        super.init()
    }

    func start() async throws {
        try await start(region: nil)
    }

    /// Start recording full display, or a global Cocoa-coordinate region.
    func start(region: CGRect?) async throws {
        guard !isRecording else { return }
        pendingRegion = region

        let content: SCShareableContent
        do {
            content = try await ScreenCaptureContent.fetch()
        } catch {
            let ns = error as NSError
            AppDelegate.writeLog("record content fail domain=\(ns.domain) code=\(ns.code) \(error.localizedDescription)")
            if !PermissionsManager.preflightScreenCapture() {
                throw CaptureError.permissionDenied
            }
            throw CaptureError.recordingFailed(
                "Could not access displays (\(ns.domain) \(ns.code): \(error.localizedDescription)). Try Quit & Reopen after toggling Screen Recording off→on."
            )
        }

        guard let display = ScreenCaptureContent.preferredDisplay(in: content) else {
            throw CaptureError.noDisplay
        }

        AppSettings.shared.ensureDirectories()
        let name = ScreenshotCapture.timestampedName(prefix: region == nil ? "Recording" : "Recording_region", ext: "mp4")
        let url = AppSettings.shared.videoDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        outputURL = url

        let ownWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = CGFloat(max(filter.pointPixelScale, 1))

        var width = display.width
        var height = display.height
        if width < 2 || height < 2 {
            width = max(2, Int(filter.contentRect.width * scale))
            height = max(2, Int(filter.contentRect.height * scale))
        }

        let config = SCStreamConfiguration()
        if let region, let source = ScreenshotCapture.displayLocalRect(global: region, display: display, scale: scale) {
            // sourceRect is in display points; output size is pixels.
            let src = source.integral
            config.sourceRect = src
            width = max(2, Int((src.width * scale).rounded(.toNearestOrAwayFromZero)))
            height = max(2, Int((src.height * scale).rounded(.toNearestOrAwayFromZero)))
        }
        width &= ~1
        height &= ~1
        // Keep encoder in a well-supported range (long 5K streams are flaky).
        let maxEdge = 2560
        if max(width, height) > maxEdge {
            let s = Double(maxEdge) / Double(max(width, height))
            width = (Int(Double(width) * s) & ~1)
            height = (Int(Double(height) * s) & ~1)
        }

        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 8
        config.showsCursor = true
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.pixelFormat = kCVPixelFormatType_32BGRA

        try prepareWriter(url: url, width: width, height: height, includeAudio: true)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

        var audioOK = true
        do {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        } catch {
            audioOK = false
            AppDelegate.writeLog("audio output unavailable, video-only: \(error.localizedDescription)")
            sampleQueue.sync { self.state.audioInput = nil }
        }

        do {
            try await stream.startCapture()
        } catch {
            cleanupWriterSync()
            if audioOK {
                AppDelegate.writeLog("startCapture with audio failed, retrying video-only: \(error)")
                try await startConfigured(
                    display: display,
                    content: content,
                    url: url,
                    width: width,
                    height: height,
                    region: region,
                    includeAudio: false
                )
                return
            }
            throw CaptureError.recordingFailed(error.localizedDescription)
        }

        self.stream = stream
        beginRecordingUI()
        PermissionsManager.shared.markScreenCaptureWorked()
        AppDelegate.writeLog("record start ok \(width)x\(height) audio=\(audioOK) region=\(region != nil) → \(url.lastPathComponent)")
    }

    private func startConfigured(
        display: SCDisplay,
        content: SCShareableContent,
        url: URL,
        width: Int,
        height: Int,
        region: CGRect?,
        includeAudio: Bool
    ) async throws {
        cleanupWriterSync()
        try prepareWriter(url: url, width: width, height: height, includeAudio: includeAudio)

        let ownWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = CGFloat(max(filter.pointPixelScale, 1))
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 8
        config.showsCursor = true
        config.capturesAudio = includeAudio
        config.pixelFormat = kCVPixelFormatType_32BGRA
        if includeAudio {
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        if let region, let source = ScreenshotCapture.displayLocalRect(global: region, display: display, scale: scale) {
            config.sourceRect = source.integral
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if includeAudio {
            try? stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        }
        try await stream.startCapture()
        self.stream = stream
        beginRecordingUI()
        PermissionsManager.shared.markScreenCaptureWorked()
        AppDelegate.writeLog("record start configured \(width)x\(height) audio=\(includeAudio)")
    }

    private func beginRecordingUI() {
        isRecording = true
        recordingDuration = 0
        recordingStartedAt = Date()
        lastStatus = "Recording…"
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let start = self.recordingStartedAt else { return }
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
        NotificationCenter.default.post(name: .recordingStateChanged, object: nil)
    }

    func stop() async throws -> URL? {
        guard isRecording else { return nil }

        durationTimer?.invalidate()
        durationTimer = nil
        recordingStartedAt = nil

        // Flush late frames
        try? await Task.sleep(nanoseconds: 250_000_000)

        if let stream {
            do {
                try await stream.stopCapture()
            } catch {
                AppDelegate.writeLog("stopCapture error: \(error)")
            }
        }
        self.stream = nil

        let frames = await finishWriter()
        isRecording = false
        recordingDuration = 0

        let rawURL = outputURL
        outputURL = nil
        pendingRegion = nil
        NotificationCenter.default.post(name: .recordingStateChanged, object: nil)

        guard let rawURL else { return nil }
        var url = rawURL
        if let repaired = MediaRepair.repairIfNeeded(url) {
            url = repaired
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let playable = MediaRepair.isPlayable(url)
        AppDelegate.writeLog("record stop frames=\(frames) bytes=\(size) playable=\(playable) \(url.lastPathComponent)")

        if size < 1000 || frames == 0 || !playable {
            lastStatus = "No frames captured"
            throw CaptureError.recordingFailed(
                "Recording did not produce a playable movie (frames=\(frames), bytes=\(size)). Try again; if it keeps failing, toggle Screen Recording off→on and Quit & Reopen."
            )
        }

        lastStatus = "Saved recording"
        PermissionsManager.shared.markScreenCaptureWorked()
        return url
    }

    // MARK: - Writer

    private func prepareWriter(url: URL, width: Int, height: Int, includeAudio: Bool) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        // Fragmented MP4: moov is written incrementally so long clips stay playable
        // even if the encoder later errors (the -16122 / missing-moov bug).
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        writer.shouldOptimizeForNetworkUse = false

        let bitrate = max(4_000_000, min(16_000_000, width * height * 4))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 30,
                AVVideoAllowFrameReorderingKey: false
            ] as [String: Any]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        videoInput.mediaTimeScale = 600

        let sourceAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: sourceAttrs
        )

        guard writer.canAdd(videoInput) else {
            throw CaptureError.recordingFailed("Cannot add video input")
        }
        writer.add(videoInput)

        var audioInput: AVAssetWriterInput?
        if includeAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 160_000
            ]
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aIn.expectsMediaDataInRealTime = true
            if writer.canAdd(aIn) {
                writer.add(aIn)
                audioInput = aIn
            }
        }

        sampleQueue.sync {
            self.state.writer = writer
            self.state.videoInput = videoInput
            self.state.audioInput = audioInput
            self.state.adaptor = adaptor
            self.state.sessionStarted = false
            self.state.basePTS = .invalid
            self.state.frameCount = 0
            self.state.audioCount = 0
            self.state.audioFailCount = 0
            self.state.lastVideoPTS = .zero
        }
    }

    private func finishWriter() async -> Int64 {
        await withCheckedContinuation { cont in
            sampleQueue.async {
                let frames = self.state.frameCount
                self.state.videoInput?.markAsFinished()
                self.state.audioInput?.markAsFinished()
                guard let writer = self.state.writer else {
                    cont.resume(returning: frames)
                    return
                }
                if writer.status == .writing || writer.status == .unknown {
                    writer.finishWriting {
                        if writer.status == .failed {
                            AppDelegate.writeLog("writer failed: \(writer.error?.localizedDescription ?? "?")")
                        }
                        self.state.clear()
                        cont.resume(returning: frames)
                    }
                } else {
                    AppDelegate.writeLog("writer status on finish: \(writer.status.rawValue) err=\(String(describing: writer.error))")
                    // Still try finishWriting so any fragments get closed
                    if writer.status == .failed {
                        writer.finishWriting {
                            self.state.clear()
                            cont.resume(returning: frames)
                        }
                    } else {
                        self.state.clear()
                        cont.resume(returning: frames)
                    }
                }
            }
        }
    }

    private func cleanupWriterSync() {
        sampleQueue.sync {
            state.writer?.cancelWriting()
            state.clear()
        }
    }

    nonisolated fileprivate func handleSample(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        guard CMSampleBufferDataIsReady(sampleBuffer), CMSampleBufferIsValid(sampleBuffer) else { return }
        let st = state
        guard let writer = st.writer else { return }
        if writer.status == .failed || writer.status == .cancelled { return }

        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid, rawPTS.isNumeric else { return }

        // Start session on first VIDEO frame only (audio-first start + mixed clocks → -16122).
        if type == .screen, !st.sessionStarted {
            guard writer.startWriting() else {
                AppDelegate.writeLog("startWriting failed: \(writer.error?.localizedDescription ?? "?")")
                return
            }
            writer.startSession(atSourceTime: .zero)
            st.basePTS = rawPTS
            st.sessionStarted = true
        }
        guard st.sessionStarted, writer.status == .writing else { return }

        let rel = CMTimeSubtract(rawPTS, st.basePTS)
        guard rel.isValid, rel.isNumeric, rel >= .zero else { return }

        switch type {
        case .screen:
            guard let input = st.videoInput, input.isReadyForMoreMediaData else { return }
            if let pb = CMSampleBufferGetImageBuffer(sampleBuffer), let adaptor = st.adaptor {
                if adaptor.append(pb, withPresentationTime: rel) {
                    st.frameCount += 1
                    st.lastVideoPTS = rel
                } else if writer.status == .failed {
                    AppDelegate.writeLog("video append failed writer: \(writer.error?.localizedDescription ?? "?")")
                }
            }
        case .audio:
            guard let input = st.audioInput, input.isReadyForMoreMediaData else { return }
            guard let retimed = Self.retimedSample(sampleBuffer, presentation: rel) else { return }
            if input.append(retimed) {
                st.audioCount += 1
                st.audioFailCount = 0
            } else {
                st.audioFailCount += 1
                if st.audioFailCount == 1 {
                    AppDelegate.writeLog("audio append fail (will retry, then drop audio): \(writer.error?.localizedDescription ?? "n/a")")
                }
                // Don't let bad audio kill the movie — disable audio after a few failures.
                if st.audioFailCount >= 8 {
                    st.audioInput = nil
                    AppDelegate.writeLog("audio disabled after repeated append failures")
                }
            }
        default:
            break
        }
    }

    nonisolated private static func retimedSample(_ sample: CMSampleBuffer, presentation: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        guard count > 0 else { return nil }
        var infos = Array(repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(sample, entryCount: count, arrayToFill: &infos, entriesNeededOut: &count)
        let first = infos[0].presentationTimeStamp
        for i in 0..<infos.count {
            let delta = CMTimeSubtract(infos[i].presentationTimeStamp, first)
            infos[i].presentationTimeStamp = CMTimeAdd(presentation, delta)
            if infos[i].decodeTimeStamp.isValid && infos[i].decodeTimeStamp.isNumeric {
                let dDelta = CMTimeSubtract(infos[i].decodeTimeStamp, first)
                infos[i].decodeTimeStamp = CMTimeAdd(presentation, dDelta)
            } else {
                infos[i].decodeTimeStamp = .invalid
            }
        }
        var out: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sample,
            sampleTimingEntryCount: count,
            sampleTimingArray: &infos,
            sampleBufferOut: &out
        )
        return status == noErr ? out : nil
    }
}

extension ScreenRecorder: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        AppDelegate.writeLog("stream stopped: \(error)")
        Task { @MainActor in
            self.isRecording = false
            self.lastStatus = error.localizedDescription
            NotificationCenter.default.post(
                name: .recordingStateChanged,
                object: nil,
                userInfo: ["error": error.localizedDescription]
            )
        }
    }
}

extension ScreenRecorder: SCStreamOutput {
    nonisolated func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of outputType: SCStreamOutputType
    ) {
        handleSample(sampleBuffer, type: outputType)
    }
}

extension Notification.Name {
    static let recordingStateChanged = Notification.Name("ScreenshotSticky.recordingStateChanged")
    static let captureItemAdded = Notification.Name("ScreenshotSticky.captureItemAdded")
    static let showSettings = Notification.Name("ScreenshotSticky.showSettings")
}

// MARK: - Repair unreadable / zero-duration captures

enum MediaRepair {
    static func isPlayable(_ url: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        // Fast header probe: mp4 ftyp / moov or fragmented moof
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        let head = (try? fh.read(upToCount: 64)) ?? Data()
        let ascii = String(data: head, encoding: .isoLatin1) ?? ""
        if ascii.contains("ftyp") || ascii.contains("moov") || ascii.contains("moof") {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            return size > 8_000
        }
        return false
    }

    /// If the file has no duration (missing moov), try ffmpeg remux; otherwise return nil.
    static func repairIfNeeded(_ url: URL) -> URL? {
        if isPlayable(url) { return url }
        AppDelegate.writeLog("repair: \(url.lastPathComponent) not playable, attempting remux")
        if let remuxed = remuxWithFFmpeg(url), isPlayable(remuxed) {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.moveItem(at: remuxed, to: url)
            return url
        }
        return isPlayable(url) ? url : nil
    }

    private static func remuxWithFFmpeg(_ url: URL) -> URL? {
        let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let bin = ffmpeg else { return nil }
        let dest = url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "_fixed.mp4")
        try? FileManager.default.removeItem(at: dest)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-y", "-err_detect", "ignore_err", "-i", url.path, "-c", "copy", "-movflags", "+faststart", dest.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return nil
        }
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: dest.path) else { return nil }
        return dest
    }
}
