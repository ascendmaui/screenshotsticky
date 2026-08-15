import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit
import VideoToolbox

/// Full-screen recorder with system audio via ScreenCaptureKit.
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
    private var useAudio = true

    private let sampleQueue = DispatchQueue(label: "com.screenshotsticky.recorder.samples", qos: .userInitiated)

    private final class WriterState: @unchecked Sendable {
        var writer: AVAssetWriter?
        var videoInput: AVAssetWriterInput?
        var audioInput: AVAssetWriterInput?
        var adaptor: AVAssetWriterInputPixelBufferAdaptor?
        var sessionStarted = false
        var frameCount: Int64 = 0
        var audioCount: Int64 = 0

        func clear() {
            writer = nil
            videoInput = nil
            audioInput = nil
            adaptor = nil
            sessionStarted = false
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

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = CGFloat(max(filter.pointPixelScale, 1))

        var width = display.width
        var height = display.height
        if width < 2 || height < 2 {
            width = max(2, Int(filter.contentRect.width * scale))
            height = max(2, Int(filter.contentRect.height * scale))
        }

        let config = SCStreamConfiguration()
        if let region, let source = ScreenshotCapture.displayLocalRect(global: region, display: display, scale: scale) {
            config.sourceRect = source
            width = max(2, Int(source.width * scale))
            height = max(2, Int(source.height * scale))
        }
        width &= ~1
        height &= ~1

        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 8
        config.showsCursor = true
        config.capturesAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.pixelFormat = kCVPixelFormatType_32BGRA

        try prepareWriter(url: url, width: width, height: height)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

        useAudio = true
        do {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        } catch {
            // System audio optional — still record video
            useAudio = false
            AppDelegate.writeLog("audio output unavailable, video-only: \(error.localizedDescription)")
            sampleQueue.sync { self.state.audioInput = nil }
        }

        do {
            try await stream.startCapture()
        } catch {
            cleanupWriterSync()
            // Retry once without audio if start fails
            if useAudio {
                AppDelegate.writeLog("startCapture with audio failed, retrying video-only: \(error)")
                try await startVideoOnly(display: display, url: url, width: width, height: height)
                return
            }
            throw CaptureError.recordingFailed(error.localizedDescription)
        }

        self.stream = stream
        beginRecordingUI()
        PermissionsManager.shared.markScreenCaptureWorked()
        AppDelegate.writeLog("record start ok \(width)x\(height) audio=\(useAudio) → \(url.lastPathComponent)")
    }

    private func startVideoOnly(display: SCDisplay, url: URL, width: Int, height: Int) async throws {
        cleanupWriterSync()
        try prepareWriter(url: url, width: width, height: height, includeAudio: false)
        useAudio = false

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 8
        config.showsCursor = true
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()
        self.stream = stream
        beginRecordingUI()
        PermissionsManager.shared.markScreenCaptureWorked()
        AppDelegate.writeLog("record start video-only ok \(width)x\(height)")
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

        // Brief grace so late frames flush
        try? await Task.sleep(nanoseconds: 150_000_000)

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

        let url = outputURL
        outputURL = nil
        NotificationCenter.default.post(name: .recordingStateChanged, object: nil)

        guard let url else { return nil }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        AppDelegate.writeLog("record stop frames=\(frames) bytes=\(size) \(url.lastPathComponent)")

        if size < 1000 || frames == 0 {
            lastStatus = "No frames captured"
            throw CaptureError.recordingFailed(
                "No video frames were written (frames=\(frames), bytes=\(size)). If Screen Recording is ON, toggle it off/on for ScreenshotSticky, Quit & Reopen, then try again."
            )
        }

        lastStatus = "Saved recording"
        PermissionsManager.shared.markScreenCaptureWorked()
        return url
    }

    // MARK: - Writer

    private func prepareWriter(url: URL, width: Int, height: Int, includeAudio: Bool = true) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: max(2_000_000, width * height),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 30
            ] as [String: Any]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true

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
            self.state.frameCount = 0
            self.state.audioCount = 0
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
                if writer.status == .writing {
                    writer.finishWriting {
                        if writer.status == .failed {
                            AppDelegate.writeLog("writer failed: \(writer.error?.localizedDescription ?? "?")")
                        }
                        self.state.clear()
                        cont.resume(returning: frames)
                    }
                } else {
                    AppDelegate.writeLog("writer status on finish: \(writer.status.rawValue) err=\(String(describing: writer.error))")
                    self.state.clear()
                    cont.resume(returning: frames)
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
        if writer.status == .failed { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)

        if !st.sessionStarted {
            guard writer.startWriting() else {
                AppDelegate.writeLog("startWriting failed: \(writer.error?.localizedDescription ?? "?")")
                return
            }
            writer.startSession(atSourceTime: pts)
            st.sessionStarted = true
        }
        guard writer.status == .writing else { return }

        switch type {
        case .screen:
            guard let input = st.videoInput, input.isReadyForMoreMediaData else { return }
            // Prefer pixel-buffer adaptor (reliable for BGRA frames from SCStream)
            if let pb = CMSampleBufferGetImageBuffer(sampleBuffer), let adaptor = st.adaptor {
                if adaptor.append(pb, withPresentationTime: pts) {
                    st.frameCount += 1
                }
            } else if input.append(sampleBuffer) {
                st.frameCount += 1
            }
        case .audio:
            guard let input = st.audioInput, input.isReadyForMoreMediaData else { return }
            if input.append(sampleBuffer) {
                st.audioCount += 1
            }
        default:
            // .microphone (newer SDKs) and future SCStreamOutputType values
            break
        }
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
