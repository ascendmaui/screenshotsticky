import AppKit
import AVFoundation
import CoreMedia
import ScreenCaptureKit
import ScreenshotStickyCore
import VideoToolbox

/// Full-screen, region, or audio-only recorder supporting independent toggles for
/// Screen, System Audio, default Microphone, and connected audio input devices.
/// Writes fragmented MP4 / M4A with one named AAC track per enabled audio source.
@MainActor
final class ScreenRecorder: NSObject, ObservableObject {
    static let shared = ScreenRecorder()

    @Published private(set) var isRecording = false
    @Published private(set) var recordingDuration: TimeInterval = 0
    @Published private(set) var lastStatus: String = ""

    private var stream: SCStream?
    private var audioPipelines: [AudioCapturePipeline] = []
    private var outputURL: URL?
    private var durationTimer: Timer?
    private var recordingStartedAt: Date?
    private var pendingRegion: CGRect?
    private var activePlan: RecordingPlan?
    private var usedSCStream = false

    private let sampleQueue = DispatchQueue(label: "com.screenshotsticky.recorder.samples", qos: .userInitiated)

    /// Shared immutable-after-swap bridge accessed from SCK and AVCapture callbacks on `sampleQueue`.
    private final class ActiveBridge: @unchecked Sendable {
        private let lock = NSLock()
        private var _writer: MultiTrackRecordingWriter?
        private var _discardScreenFrames = false

        var writer: MultiTrackRecordingWriter? {
            lock.withLock { _writer }
        }

        var discardScreenFrames: Bool {
            lock.withLock { _discardScreenFrames }
        }

        func set(writer: MultiTrackRecordingWriter?, discardScreenFrames: Bool) {
            lock.withLock {
                _writer = writer
                _discardScreenFrames = discardScreenFrames
            }
        }

        func clear() {
            lock.withLock {
                _writer = nil
                _discardScreenFrames = false
            }
        }
    }

    private let bridge = ActiveBridge()

    private override init() {
        super.init()
    }

    func start() async throws {
        try await start(region: nil)
    }

    /// Start recording according to the user's persisted `RecordingSourceSelection`.
    func start(region: CGRect?) async throws {
        guard !isRecording else { return }
        pendingRegion = region

        AudioSourceCatalog.shared.refresh()
        let available = AudioSourceCatalog.shared.sources
        let rawPlan = RecordingSourceSettings.shared.plan(available: available)

        guard !rawPlan.isEmpty else {
            let msg = "Nothing selected — enable at least one source in Settings → Recording Sources."
            lastStatus = msg
            AppDelegate.writeLog("record refused: no sources enabled")
            throw CaptureError.recordingFailed(msg)
        }

        // Check microphone permission if any mic or external audio input is requested.
        var plan = rawPlan
        var statusNotice: String?
        let requestsMicOrDevice = plan.audioTracks.contains { $0.id != .systemAudio }

        if requestsMicOrDevice {
            var auth = AVCaptureDevice.authorizationStatus(for: .audio)
            if auth == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .audio)
                auth = granted ? .authorized : .denied
            }

            if auth != .authorized {
                let keptTracks = plan.audioTracks.filter { $0.id == .systemAudio }
                plan = RecordingPlan(screen: plan.screen, audioTracks: keptTracks)
                let notice = "Microphone access denied — skipping microphone and audio input devices."
                statusNotice = notice
                lastStatus = notice
                AppDelegate.writeLog("record mic permission denied; remaining screen=\(plan.screen) audioTracks=\(plan.audioTracks.count)")

                if plan.isEmpty {
                    let msg = "Microphone access is denied and no other sources are enabled. Allow Microphone in System Settings → Privacy & Security."
                    lastStatus = msg
                    throw CaptureError.recordingFailed(msg)
                }
            }
        }

        let wantsScreen = plan.screen
        let wantsSystemAudio = plan.audioTracks.contains { $0.id == .systemAudio }
        let wantsMic = plan.audioTracks.contains { $0.id == .microphone }
        let otherDeviceTracks = plan.audioTracks.filter {
            if case .device = $0.id { return true }
            return false
        }

        // Only require SCStream (and Screen Recording permission) when Screen or System Audio is enabled.
        let needsSCStream = wantsScreen || wantsSystemAudio
        let useSCStreamForMic: Bool
        if wantsMic && needsSCStream {
            if #available(macOS 15.0, *) {
                useSCStreamForMic = true
            } else {
                useSCStreamForMic = false
            }
        } else {
            useSCStreamForMic = false
        }

        // Determine which audio tracks will use AVCaptureSession.
        var avCaptureTracks: [AudioTrackPlan] = []
        if wantsMic && !useSCStreamForMic {
            if let micTrack = plan.audioTracks.first(where: { $0.id == .microphone }) {
                avCaptureTracks.append(micTrack)
            }
        }
        avCaptureTracks.append(contentsOf: otherDeviceTracks)

        // Resolve output file URL & container type.
        AppSettings.shared.ensureDirectories()
        let isAudioOnly = plan.isAudioOnly
        let fileType: AVFileType = isAudioOnly ? .m4a : .mp4
        let prefix: String
        let ext: String
        if isAudioOnly {
            prefix = "Recording_audio"
            ext = "m4a"
        } else {
            prefix = region == nil ? "Recording" : "Recording_region"
            ext = "mp4"
        }
        let name = ScreenshotCapture.timestampedName(prefix: prefix, ext: ext)
        let url = AppSettings.shared.videoDirectory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        outputURL = url
        activePlan = plan

        // Build audio track configs in planned order.
        let audioConfigs = plan.audioTracks.map { Self.makeAudioTrackConfig(for: $0) }

        if !needsSCStream {
            // Pure audio-only path using AVCaptureSession (no Screen Recording permission or SCStream).
            try startAudioOnlyCapture(
                url: url,
                audioConfigs: audioConfigs,
                avCaptureTracks: avCaptureTracks,
                statusNotice: statusNotice
            )
            return
        }

        // SCStream path (screen and/or system audio, plus optional SCStream mic on macOS 15+ and AVCapture devices).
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

        let ownWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = CGFloat(max(filter.pointPixelScale, 1))

        let videoDimensions = Self.resolveVideoDimensions(
            display: display,
            filter: filter,
            scale: scale,
            region: region,
            wantsScreen: wantsScreen
        )

        let config = Self.makeSCStreamConfiguration(
            display: display,
            scale: scale,
            region: wantsScreen ? region : nil,
            width: videoDimensions.width,
            height: videoDimensions.height,
            capturesAudio: wantsSystemAudio,
            captureMicrophone: useSCStreamForMic,
            microphoneDeviceID: useSCStreamForMic ? AudioSourceCatalog.shared.defaultMicrophoneUID : nil
        )

        let videoConfig: VideoTrackConfig? = wantsScreen
            ? VideoTrackConfig(width: videoDimensions.width, height: videoDimensions.height, frameRate: 30)
            : nil

        let writer = try MultiTrackRecordingWriter(
            url: url,
            fileType: fileType,
            video: videoConfig,
            audioTracks: audioConfigs,
            logger: { AppDelegate.writeLog($0) }
        )
        bridge.set(writer: writer, discardScreenFrames: !wantsScreen)

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)

        var scAudioAttached = false
        if wantsSystemAudio {
            do {
                try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
                scAudioAttached = true
            } catch {
                AppDelegate.writeLog("system audio output unavailable: \(error.localizedDescription)")
                writer.disableAudioTrack(.systemAudio)
            }
        }

        var scMicAttached = false
        if useSCStreamForMic {
            if #available(macOS 15.0, *) {
                do {
                    try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: sampleQueue)
                    scMicAttached = true
                } catch {
                    AppDelegate.writeLog("SCStream mic output unavailable, falling back to AVCaptureSession: \(error.localizedDescription)")
                    if let micTrack = plan.audioTracks.first(where: { $0.id == .microphone }) {
                        avCaptureTracks.insert(micTrack, at: 0)
                    }
                }
            }
        }

        // Start AVCaptureSession pipelines for any non-SCStream audio inputs.
        let pipelines = buildAndStartAudioPipelines(for: avCaptureTracks, writer: writer)

        do {
            try await stream.startCapture()
        } catch {
            stopAudioPipelines(pipelines)
            cleanupWriterSync()
            // Preserve existing video-only retry fallback when SCStream audio fails on a screen recording.
            if wantsScreen && (wantsSystemAudio || scAudioAttached || scMicAttached) {
                AppDelegate.writeLog("startCapture with audio failed, retrying video-only: \(error)")
                try await startVideoOnlyFallback(
                    display: display,
                    content: content,
                    url: url,
                    width: videoDimensions.width,
                    height: videoDimensions.height,
                    region: region
                )
                return
            }
            throw CaptureError.recordingFailed(error.localizedDescription)
        }

        self.stream = stream
        self.audioPipelines = pipelines
        self.usedSCStream = true
        beginRecordingUI(statusNotice: statusNotice)
        PermissionsManager.shared.markScreenCaptureWorked()
        AppDelegate.writeLog(
            "record start ok screen=\(wantsScreen) \(videoDimensions.width)x\(videoDimensions.height) " +
            "tracks=\(audioConfigs.map(\.id.rawValue).joined(separator: ",")) region=\(region != nil) → \(url.lastPathComponent)"
        )
    }

    private func startAudioOnlyCapture(
        url: URL,
        audioConfigs: [AudioTrackConfig],
        avCaptureTracks: [AudioTrackPlan],
        statusNotice: String?
    ) throws {
        let writer = try MultiTrackRecordingWriter(
            url: url,
            fileType: .m4a,
            video: nil,
            audioTracks: audioConfigs,
            logger: { AppDelegate.writeLog($0) }
        )
        bridge.set(writer: writer, discardScreenFrames: true)

        let pipelines = buildAndStartAudioPipelines(for: avCaptureTracks, writer: writer)
        guard !pipelines.isEmpty else {
            cleanupWriterSync()
            let msg = "No selected audio input devices could be opened."
            lastStatus = msg
            throw CaptureError.recordingFailed(msg)
        }

        self.stream = nil
        self.audioPipelines = pipelines
        self.usedSCStream = false
        beginRecordingUI(statusNotice: statusNotice)
        AppDelegate.writeLog(
            "record start audio-only tracks=\(audioConfigs.map(\.id.rawValue).joined(separator: ",")) → \(url.lastPathComponent)"
        )
    }

    private func startVideoOnlyFallback(
        display: SCDisplay,
        content: SCShareableContent,
        url: URL,
        width: Int,
        height: Int,
        region: CGRect?
    ) async throws {
        cleanupWriterSync()
        let videoConfig = VideoTrackConfig(width: width, height: height, frameRate: 30)
        let writer = try MultiTrackRecordingWriter(
            url: url,
            fileType: .mp4,
            video: videoConfig,
            audioTracks: [],
            logger: { AppDelegate.writeLog($0) }
        )
        bridge.set(writer: writer, discardScreenFrames: false)
        activePlan = RecordingPlan(screen: true, audioTracks: [])

        let ownWindows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == Bundle.main.bundleIdentifier
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        let scale = CGFloat(max(filter.pointPixelScale, 1))
        let config = Self.makeSCStreamConfiguration(
            display: display,
            scale: scale,
            region: region,
            width: width,
            height: height,
            capturesAudio: false,
            captureMicrophone: false,
            microphoneDeviceID: nil
        )

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()

        self.stream = stream
        self.audioPipelines = []
        self.usedSCStream = true
        beginRecordingUI(statusNotice: "Audio unavailable — recording video only")
        PermissionsManager.shared.markScreenCaptureWorked()
        AppDelegate.writeLog("record start video-only fallback \(width)x\(height)")
    }

    private func buildAndStartAudioPipelines(
        for tracks: [AudioTrackPlan],
        writer: MultiTrackRecordingWriter
    ) -> [AudioCapturePipeline] {
        var started: [AudioCapturePipeline] = []
        for track in tracks {
            guard let device = AudioSourceCatalog.shared.captureDevice(for: track.id) else {
                AppDelegate.writeLog("audio device missing for \(track.id.rawValue), disabling track")
                writer.disableAudioTrack(track.id)
                continue
            }
            do {
                let pipeline = try AudioCapturePipeline(
                    trackID: track.id,
                    device: device,
                    queue: sampleQueue,
                    writer: writer
                )
                pipeline.start()
                started.append(pipeline)
            } catch {
                AppDelegate.writeLog("failed to start audio device \(device.localizedName): \(error.localizedDescription)")
                writer.disableAudioTrack(track.id)
            }
        }
        return started
    }

    private func stopAudioPipelines(_ pipelines: [AudioCapturePipeline]) {
        for pipeline in pipelines {
            pipeline.stop()
        }
    }

    private func beginRecordingUI(statusNotice: String? = nil) {
        isRecording = true
        recordingDuration = 0
        recordingStartedAt = Date()
        lastStatus = statusNotice ?? "Recording…"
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

        // Flush late frames/samples
        try? await Task.sleep(nanoseconds: 250_000_000)

        if let stream {
            do {
                try await stream.stopCapture()
            } catch {
                AppDelegate.writeLog("stopCapture error: \(error)")
            }
        }
        self.stream = nil

        stopAudioPipelines(audioPipelines)
        audioPipelines.removeAll()

        let activeWriter = bridge.writer
        bridge.clear()

        // Drain any already-queued sample callbacks before finishing the writer.
        await withCheckedContinuation { cont in
            sampleQueue.async {
                cont.resume()
            }
        }

        let summary: RecordingSummary
        if let activeWriter {
            summary = await activeWriter.finish()
        } else {
            summary = RecordingSummary(videoFrames: 0, audioSamplesByTrack: [:])
        }

        let wasAudioOnly = activePlan?.isAudioOnly ?? false
        let didUseSCStream = usedSCStream
        isRecording = false
        recordingDuration = 0

        let rawURL = outputURL
        outputURL = nil
        pendingRegion = nil
        activePlan = nil
        usedSCStream = false
        NotificationCenter.default.post(name: .recordingStateChanged, object: nil)

        guard let rawURL else { return nil }
        var url = rawURL
        if let repaired = MediaRepair.repairIfNeeded(url) {
            url = repaired
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let playable = MediaRepair.isPlayable(url)
        AppDelegate.writeLog(
            "record stop audioOnly=\(wasAudioOnly) frames=\(summary.videoFrames) " +
            "audioSamples=\(summary.totalAudioSamples) bytes=\(size) playable=\(playable) \(url.lastPathComponent)"
        )

        if wasAudioOnly {
            if size < 500 || summary.totalAudioSamples == 0 || !playable {
                lastStatus = "No audio captured"
                throw CaptureError.recordingFailed(
                    "Recording did not produce a playable audio file (samples=\(summary.totalAudioSamples), bytes=\(size))."
                )
            }
            lastStatus = "Saved audio recording"
        } else {
            if size < 1000 || summary.videoFrames == 0 || !playable {
                lastStatus = "No frames captured"
                throw CaptureError.recordingFailed(
                    "Recording did not produce a playable movie (frames=\(summary.videoFrames), bytes=\(size)). Try again; if it keeps failing, toggle Screen Recording off→on and Quit & Reopen."
                )
            }
            lastStatus = "Saved recording"
        }

        if didUseSCStream {
            PermissionsManager.shared.markScreenCaptureWorked()
        }
        return url
    }

    // MARK: - Helpers

    private func cleanupWriterSync() {
        let activeWriter = bridge.writer
        bridge.clear()
        sampleQueue.sync {
            activeWriter?.cancel()
        }
    }

    private static func makeAudioTrackConfig(for track: AudioTrackPlan) -> AudioTrackConfig {
        switch track.id {
        case .systemAudio:
            return AudioTrackConfig(
                id: track.id,
                title: track.title,
                sampleRate: 48_000,
                channels: 2,
                bitrate: 160_000
            )
        case .microphone, .device:
            return AudioTrackConfig(
                id: track.id,
                title: track.title,
                sampleRate: 48_000,
                channels: 1,
                bitrate: 128_000
            )
        case .screen:
            return AudioTrackConfig(
                id: track.id,
                title: track.title,
                sampleRate: 48_000,
                channels: 2,
                bitrate: 160_000
            )
        }
    }

    private static func resolveVideoDimensions(
        display: SCDisplay,
        filter: SCContentFilter,
        scale: CGFloat,
        region: CGRect?,
        wantsScreen: Bool
    ) -> (width: Int, height: Int) {
        if !wantsScreen {
            // Audio-only with System Audio: tiny 2x2 dummy video stream whose frames are discarded.
            return (2, 2)
        }

        var width = display.width
        var height = display.height
        if width < 2 || height < 2 {
            width = max(2, Int(filter.contentRect.width * scale))
            height = max(2, Int(filter.contentRect.height * scale))
        }

        if let region, let source = ScreenshotCapture.displayLocalRect(global: region, display: display, scale: scale) {
            let src = source.integral
            width = max(2, Int((src.width * scale).rounded(.toNearestOrAwayFromZero)))
            height = max(2, Int((src.height * scale).rounded(.toNearestOrAwayFromZero)))
        }

        width &= ~1
        height &= ~1
        let maxEdge = 2560
        if max(width, height) > maxEdge {
            let s = Double(maxEdge) / Double(max(width, height))
            width = max(2, Int(Double(width) * s) & ~1)
            height = max(2, Int(Double(height) * s) & ~1)
        }
        return (max(2, width), max(2, height))
    }

    private static func makeSCStreamConfiguration(
        display: SCDisplay,
        scale: CGFloat,
        region: CGRect?,
        width: Int,
        height: Int,
        capturesAudio: Bool,
        captureMicrophone: Bool,
        microphoneDeviceID: String?
    ) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: width <= 2 ? 2 : 30)
        config.queueDepth = width <= 2 ? 2 : 8
        config.showsCursor = width > 2
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = capturesAudio
        if capturesAudio {
            config.sampleRate = 48_000
            config.channelCount = 2
        }
        if #available(macOS 15.0, *) {
            config.captureMicrophone = captureMicrophone
            if captureMicrophone, let microphoneDeviceID {
                config.microphoneCaptureDeviceID = microphoneDeviceID
            }
        }
        if let region, let source = ScreenshotCapture.displayLocalRect(global: region, display: display, scale: scale) {
            config.sourceRect = source.integral
        }
        return config
    }

    nonisolated fileprivate func handleSample(_ sampleBuffer: CMSampleBuffer, type: SCStreamOutputType) {
        guard let writer = bridge.writer else { return }

        switch type {
        case .screen:
            if bridge.discardScreenFrames { return }
            guard CMSampleBufferDataIsReady(sampleBuffer), CMSampleBufferIsValid(sampleBuffer) else { return }
            let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            writer.appendVideo(pb, hostTime: rawPTS)

        case .audio:
            writer.appendAudio(trackID: .systemAudio, sampleBuffer: sampleBuffer)

        default:
            if #available(macOS 15.0, *), type == .microphone {
                writer.appendAudio(trackID: .microphone, sampleBuffer: sampleBuffer)
            }
        }
    }
}

// MARK: - AVCaptureSession audio pipeline for external devices (and macOS 14 / audio-only mic)

private final class AudioCapturePipeline: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    let trackID: RecordingSourceID
    private let session: AVCaptureSession
    private weak var writer: MultiTrackRecordingWriter?

    init(
        trackID: RecordingSourceID,
        device: AVCaptureDevice,
        queue: DispatchQueue,
        writer: MultiTrackRecordingWriter
    ) throws {
        self.trackID = trackID
        self.session = AVCaptureSession()
        self.writer = writer
        super.init()

        session.beginConfiguration()
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw CaptureError.recordingFailed("Cannot add audio input \(device.localizedName)")
        }
        session.addInput(input)

        let output = AVCaptureAudioDataOutput()
        // Force LPCM 48 kHz mono so all device tracks feed consistent PCM to the AAC encoder.
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw CaptureError.recordingFailed("Cannot add audio output for \(device.localizedName)")
        }
        session.addOutput(output)
        session.commitConfiguration()
    }

    func start() {
        session.startRunning()
    }

    func stop() {
        if session.isRunning {
            session.stopRunning()
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let writer else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let hostPTS: CMTime
        if let syncClock = session.synchronizationClock {
            hostPTS = CMSyncConvertTime(rawPTS, from: syncClock, to: CMClockGetHostTimeClock())
        } else {
            hostPTS = rawPTS
        }
        writer.appendAudio(trackID: trackID, sampleBuffer: sampleBuffer, hostTime: hostPTS)
    }
}

extension ScreenRecorder: SCStreamDelegate {
    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        AppDelegate.writeLog("stream stopped: \(error)")
        Task { @MainActor in
            self.stopAudioPipelines(self.audioPipelines)
            self.audioPipelines.removeAll()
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
        // Fast header probe: mp4/m4a ftyp / moov or fragmented moof
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        let head = (try? fh.read(upToCount: 64)) ?? Data()
        let ascii = String(data: head, encoding: .isoLatin1) ?? ""
        if ascii.contains("ftyp") || ascii.contains("moov") || ascii.contains("moof") {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
            let minBytes: Int64 = (url.pathExtension.lowercased() == "m4a") ? 500 : 8_000
            return size > minBytes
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
        let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
        let dest = url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + "_fixed.\(ext)")
        try? FileManager.default.removeItem(at: dest)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = ["-y", "-err_detect", "ignore_err", "-i", url.path, "-map", "0", "-c", "copy", "-movflags", "+faststart", dest.path]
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
