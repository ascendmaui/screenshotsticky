import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

/// Video track configuration for `MultiTrackRecordingWriter`.
public struct VideoTrackConfig: Equatable, Hashable, Sendable {
    public let width: Int
    public let height: Int
    public let frameRate: Int
    public let bitrate: Int?

    public init(width: Int, height: Int, frameRate: Int = 30, bitrate: Int? = nil) {
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.bitrate = bitrate
    }
}

/// Audio track configuration for `MultiTrackRecordingWriter`.
public struct AudioTrackConfig: Equatable, Hashable, Sendable {
    public let id: RecordingSourceID
    public let title: String
    public let sampleRate: Double
    public let channels: Int
    public let bitrate: Int

    public init(
        id: RecordingSourceID,
        title: String,
        sampleRate: Double = 48_000,
        channels: Int = 2,
        bitrate: Int = 160_000
    ) {
        self.id = id
        self.title = title
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitrate = bitrate
    }
}

/// Summary returned when `MultiTrackRecordingWriter.finish()` completes.
public struct RecordingSummary: Equatable, Sendable {
    public let videoFrames: Int64
    public let audioSamplesByTrack: [RecordingSourceID: Int64]
    public let droppedAudioTracks: Set<RecordingSourceID>
    public let writerError: String?

    public init(
        videoFrames: Int64,
        audioSamplesByTrack: [RecordingSourceID: Int64],
        droppedAudioTracks: Set<RecordingSourceID> = [],
        writerError: String? = nil
    ) {
        self.videoFrames = videoFrames
        self.audioSamplesByTrack = audioSamplesByTrack
        self.droppedAudioTracks = droppedAudioTracks
        self.writerError = writerError
    }

    public var totalAudioSamples: Int64 {
        audioSamplesByTrack.values.reduce(0, +)
    }

    public var hasAnyMedia: Bool {
        videoFrames > 0 || totalAudioSamples > 0
    }
}

/// Thread-safe AVFoundation wrapper around `AVAssetWriter` supporting optional H.264 video
/// plus 0..N independent named AAC audio tracks in a fragmented MP4 or M4A container.
public final class MultiTrackRecordingWriter: @unchecked Sendable {
    public enum WriterError: LocalizedError {
        case noTracksConfigured
        case invalidVideoDimensions
        case cannotAddVideoInput
        case cannotAddAudioInput(RecordingSourceID)

        public var errorDescription: String? {
            switch self {
            case .noTracksConfigured:
                return "No video or audio tracks were configured for the recording writer."
            case .invalidVideoDimensions:
                return "Video dimensions must be at least 2x2."
            case .cannotAddVideoInput:
                return "Cannot add video input to AVAssetWriter."
            case .cannotAddAudioInput(let id):
                return "Cannot add audio input for \(id.rawValue) to AVAssetWriter."
            }
        }
    }

    private struct AudioTrackState {
        let config: AudioTrackConfig
        var input: AVAssetWriterInput?
        var sampleCount: Int64 = 0
        var consecutiveFailures: Int = 0
        var dropped: Bool = false
        var lastPTS: CMTime = .invalid
    }

    public let outputURL: URL
    public let fileType: AVFileType
    public let hasVideo: Bool
    public let configuredAudioTracks: [AudioTrackConfig]

    private let lock = NSLock()
    private let maxConsecutiveAudioFailures: Int
    private let logger: ((String) -> Void)?

    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioTracks: [RecordingSourceID: AudioTrackState] = [:]
    private var audioTrackOrder: [RecordingSourceID] = []

    private var sessionStarted = false
    private var isFinished = false
    private var basePTS = CMTime.invalid
    private var videoFrameCount: Int64 = 0
    private var lastVideoPTS = CMTime.invalid

    public init(
        url: URL,
        fileType: AVFileType,
        video: VideoTrackConfig?,
        audioTracks: [AudioTrackConfig],
        movieFragmentInterval: CMTime = CMTime(seconds: 2, preferredTimescale: 600),
        maxConsecutiveAudioFailures: Int = 8,
        logger: ((String) -> Void)? = nil
    ) throws {
        guard video != nil || !audioTracks.isEmpty else {
            throw WriterError.noTracksConfigured
        }

        if let video, (video.width < 2 || video.height < 2) {
            throw WriterError.invalidVideoDimensions
        }

        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        // Fragmented MP4/M4A: moov/moof written incrementally so a mid-stream glitch
        // still leaves a playable recording.
        if movieFragmentInterval.isValid && movieFragmentInterval.isNumeric && movieFragmentInterval > .zero {
            writer.movieFragmentInterval = movieFragmentInterval
        }
        writer.shouldOptimizeForNetworkUse = false

        var createdVideoInput: AVAssetWriterInput?
        var createdAdaptor: AVAssetWriterInputPixelBufferAdaptor?

        if let video {
            let width = max(2, video.width & ~1)
            let height = max(2, video.height & ~1)
            let bitrate = video.bitrate ?? max(4_000_000, min(16_000_000, width * height * 4))
            let videoSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoExpectedSourceFrameRateKey: video.frameRate,
                    AVVideoMaxKeyFrameIntervalKey: video.frameRate,
                    AVVideoAllowFrameReorderingKey: false
                ] as [String: Any]
            ]

            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vIn.expectsMediaDataInRealTime = true
            vIn.mediaTimeScale = 600

            let sourceAttrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:]
            ]
            let pxAdaptor = AVAssetWriterInputPixelBufferAdaptor(
                assetWriterInput: vIn,
                sourcePixelBufferAttributes: sourceAttrs
            )

            guard writer.canAdd(vIn) else {
                throw WriterError.cannotAddVideoInput
            }
            writer.add(vIn)
            createdVideoInput = vIn
            createdAdaptor = pxAdaptor
        }

        var trackMap: [RecordingSourceID: AudioTrackState] = [:]
        var trackOrder: [RecordingSourceID] = []

        for track in audioTracks {
            guard trackMap[track.id] == nil else { continue }
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: track.sampleRate,
                AVNumberOfChannelsKey: track.channels,
                AVEncoderBitRateKey: track.bitrate
            ]
            let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aIn.expectsMediaDataInRealTime = true
            aIn.metadata = Self.makeTrackMetadata(title: track.title)
            aIn.extendedLanguageTag = "und"

            guard writer.canAdd(aIn) else {
                throw WriterError.cannotAddAudioInput(track.id)
            }
            writer.add(aIn)
            trackMap[track.id] = AudioTrackState(config: track, input: aIn)
            trackOrder.append(track.id)
        }

        self.outputURL = url
        self.fileType = fileType
        self.hasVideo = (video != nil)
        self.configuredAudioTracks = trackOrder.compactMap { trackMap[$0]?.config }
        self.maxConsecutiveAudioFailures = max(1, maxConsecutiveAudioFailures)
        self.logger = logger
        self.writer = writer
        self.videoInput = createdVideoInput
        self.adaptor = createdAdaptor
        self.audioTracks = trackMap
        self.audioTrackOrder = trackOrder
    }

    /// Appends a BGRA video frame with its host-time presentation timestamp.
    @discardableResult
    public func appendVideo(_ pixelBuffer: CVPixelBuffer, hostTime: CMTime) -> Bool {
        guard hostTime.isValid, hostTime.isNumeric else { return false }

        lock.lock()
        defer { lock.unlock() }

        guard !isFinished, hasVideo, let writer, let videoInput, let adaptor else { return false }
        if writer.status == .failed || writer.status == .cancelled { return false }

        if !sessionStarted {
            guard writer.startWriting() else {
                logger?("startWriting failed: \(writer.error?.localizedDescription ?? "?")")
                return false
            }
            writer.startSession(atSourceTime: .zero)
            basePTS = hostTime
            sessionStarted = true
        }

        guard writer.status == .writing else { return false }

        let rel = CMTimeSubtract(hostTime, basePTS)
        guard rel.isValid, rel.isNumeric, rel >= .zero else { return false }
        if lastVideoPTS.isValid && rel <= lastVideoPTS { return false }

        guard videoInput.isReadyForMoreMediaData else { return false }

        if adaptor.append(pixelBuffer, withPresentationTime: rel) {
            videoFrameCount += 1
            lastVideoPTS = rel
            return true
        } else if writer.status == .failed {
            logger?("video append failed writer: \(writer.error?.localizedDescription ?? "?")")
        }
        return false
    }

    /// Appends an audio sample buffer to the specified audio track.
    /// Pass `hostTime` when the sample's native timestamp belongs to a different clock
    /// (e.g., converted via `CMSyncConvertTime` from an `AVCaptureSession` clock).
    @discardableResult
    public func appendAudio(
        trackID: RecordingSourceID,
        sampleBuffer: CMSampleBuffer,
        hostTime: CMTime? = nil
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard !isFinished, let writer else { return false }
        if writer.status == .failed || writer.status == .cancelled { return false }
        guard var track = audioTracks[trackID], !track.dropped, let input = track.input else {
            return false
        }

        guard CMSampleBufferDataIsReady(sampleBuffer),
              CMSampleBufferIsValid(sampleBuffer),
              let fmt = CMSampleBufferGetFormatDescription(sampleBuffer),
              CMFormatDescriptionGetMediaType(fmt) == kCMMediaType_Audio else {
            recordAudioFailure(for: trackID, track: &track, reason: "invalid audio sample buffer", writer: writer)
            return false
        }

        let rawPTS = hostTime ?? CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid, rawPTS.isNumeric else {
            recordAudioFailure(for: trackID, track: &track, reason: "invalid PTS", writer: writer)
            return false
        }

        // Start session on first video frame when video is present;
        // for audio-only recordings, start session on first valid audio sample.
        if !sessionStarted {
            if hasVideo {
                return false
            }
            guard writer.startWriting() else {
                logger?("startWriting (audio-only) failed: \(writer.error?.localizedDescription ?? "?")")
                return false
            }
            writer.startSession(atSourceTime: .zero)
            basePTS = rawPTS
            sessionStarted = true
        }

        guard writer.status == .writing else { return false }

        let rel = CMTimeSubtract(rawPTS, basePTS)
        guard rel.isValid, rel.isNumeric, rel >= .zero else { return false }
        if track.lastPTS.isValid && rel < track.lastPTS { return false }

        guard input.isReadyForMoreMediaData else { return false }
        guard let retimed = Self.retimedSample(sampleBuffer, presentation: rel) else {
            recordAudioFailure(for: trackID, track: &track, reason: "failed to retime sample", writer: writer)
            return false
        }

        if input.append(retimed) {
            track.sampleCount += 1
            track.consecutiveFailures = 0
            track.lastPTS = rel
            audioTracks[trackID] = track
            return true
        } else {
            let reason = writer.error?.localizedDescription ?? "n/a"
            recordAudioFailure(for: trackID, track: &track, reason: reason, writer: writer)
            return false
        }
    }

    /// Disables a single audio track without stopping video or other audio tracks.
    public func disableAudioTrack(_ trackID: RecordingSourceID) {
        lock.lock()
        defer { lock.unlock() }
        guard var track = audioTracks[trackID] else { return }
        if !track.dropped {
            if sessionStarted, writer?.status == .writing {
                track.input?.markAsFinished()
            }
            track.input = nil
            track.dropped = true
            audioTracks[trackID] = track
        }
    }

    /// Cancels writing immediately and clears writer resources.
    public func cancel() {
        lock.lock()
        let activeWriter = writer
        isFinished = true
        clearLocked()
        lock.unlock()

        activeWriter?.cancelWriting()
    }

    /// Finishes writing all tracks and returns a `RecordingSummary`.
    public func finish() async -> RecordingSummary {
        let snapshot: (
            writer: AVAssetWriter?,
            status: AVAssetWriter.Status,
            sessionStarted: Bool,
            frames: Int64,
            samples: [RecordingSourceID: Int64],
            dropped: Set<RecordingSourceID>
        ) = lock.withLock {
            let frames = videoFrameCount
            let samples = audioTracks.mapValues(\.sampleCount)
            let dropped = Set(audioTracks.values.filter(\.dropped).map { $0.config.id })
            let currentWriter = writer
            let status = currentWriter?.status ?? .unknown
            let started = sessionStarted

            if !isFinished {
                isFinished = true
                if started, status == .writing {
                    videoInput?.markAsFinished()
                    for id in audioTrackOrder {
                        audioTracks[id]?.input?.markAsFinished()
                    }
                }
            }
            return (currentWriter, status, started, frames, samples, dropped)
        }

        guard let activeWriter = snapshot.writer else {
            return RecordingSummary(
                videoFrames: snapshot.frames,
                audioSamplesByTrack: snapshot.samples,
                droppedAudioTracks: snapshot.dropped,
                writerError: nil
            )
        }

        let writerError: String?
        if snapshot.sessionStarted && snapshot.status == .writing {
            await activeWriter.finishWriting()
            if activeWriter.status == .failed {
                let err = activeWriter.error?.localizedDescription ?? "unknown writer error"
                self.logger?("writer failed: \(err)")
                writerError = err
            } else {
                writerError = nil
            }
        } else {
            if snapshot.status == .unknown {
                activeWriter.cancelWriting()
            }
            writerError = activeWriter.error?.localizedDescription
            if let writerError {
                logger?("writer status on finish: \(snapshot.status.rawValue) err=\(writerError)")
            }
        }

        lock.withLock {
            clearLocked()
        }

        return RecordingSummary(
            videoFrames: snapshot.frames,
            audioSamplesByTrack: snapshot.samples,
            droppedAudioTracks: snapshot.dropped,
            writerError: writerError
        )
    }

    // MARK: - Private helpers

    private func recordAudioFailure(
        for trackID: RecordingSourceID,
        track: inout AudioTrackState,
        reason: String,
        writer: AVAssetWriter
    ) {
        track.consecutiveFailures += 1
        if track.consecutiveFailures == 1 {
            logger?("audio[\(trackID.rawValue)] append fail (will retry, then drop track): \(reason)")
        }
        if track.consecutiveFailures >= maxConsecutiveAudioFailures {
            if sessionStarted && writer.status == .writing {
                track.input?.markAsFinished()
            }
            track.input = nil
            track.dropped = true
            logger?("audio[\(trackID.rawValue)] disabled after \(track.consecutiveFailures) repeated append failures")
        }
        audioTracks[trackID] = track
    }

    private func clearLocked() {
        writer = nil
        videoInput = nil
        adaptor = nil
        for id in audioTrackOrder {
            audioTracks[id]?.input = nil
        }
        sessionStarted = false
        basePTS = .invalid
    }

    private static func makeTrackMetadata(title: String) -> [AVMetadataItem] {
        let commonTitle = AVMutableMetadataItem()
        commonTitle.identifier = .commonIdentifierTitle
        commonTitle.value = title as NSString
        commonTitle.dataType = kCMMetadataBaseDataType_UTF8 as String

        let qtTrackName = AVMutableMetadataItem()
        qtTrackName.keySpace = .quickTimeUserData
        qtTrackName.key = AVMetadataKey.quickTimeUserDataKeyTrackName as NSString
        qtTrackName.value = title as NSString
        qtTrackName.dataType = kCMMetadataBaseDataType_UTF8 as String

        return [commonTitle, qtTrackName]
    }

    public static func retimedSample(_ sample: CMSampleBuffer, presentation: CMTime) -> CMSampleBuffer? {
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

    /// Reads the human-readable title of an `AVAssetTrack` across common/QuickTime/ISO metadata.
    public static func readTrackTitle(from track: AVAssetTrack) async -> String? {
        if let common = try? await track.load(.commonMetadata) {
            for item in common where item.identifier == .commonIdentifierTitle || item.commonKey == .commonKeyTitle {
                if let str = try? await item.load(.stringValue), !str.isEmpty {
                    return str
                }
            }
        }
        if let meta = try? await track.load(.metadata) {
            for item in meta {
                if item.identifier == .commonIdentifierTitle
                    || item.identifier == .quickTimeUserDataTrackName
                    || (item.keySpace == .quickTimeUserData && (item.key as? String) == "name")
                    || (item.keySpace == .isoUserData && (item.key as? String) == "name") {
                    if let str = try? await item.load(.stringValue), !str.isEmpty {
                        return str
                    }
                }
            }
        }
        return nil
    }
}
