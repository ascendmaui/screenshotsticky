import AVFoundation
import CoreImage
import Foundation

/// Export a redacted copy of a video using AVFoundation only (no ffmpeg).
///
/// The original file is never overwritten; output is written as
/// `<name>-redacted.mp4` (H.264/AAC) beside the original. Audio passes through.
public enum RedactionExporter {
    public enum Error: Swift.Error {
        case compositionFailed(String)
        case exportFailed(String)
    }

    /// Export a redacted copy of `assetURL`.
    /// - Parameter regions: redaction rectangles in normalized 0..1 coordinates.
    /// - Parameter outputURL: destination URL (caller should use `<name>-redacted.mp4`).
    /// - Returns: the output URL on success.
    public static func export(
        assetURL: URL,
        regions: [RedactionRegion],
        to outputURL: URL
    ) async throws -> URL {
        let asset = AVURLAsset(url: assetURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Error.compositionFailed("No video track")
        }
        let size = try await track.load(.naturalSize)
        let duration = try await asset.load(.duration)

        let composition = AVMutableComposition()
        guard let compVideo = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw Error.compositionFailed("Could not create composition video track")
        }

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        if let sourceVideo = videoTracks.first {
            try compVideo.insertTimeRange(CMTimeRange(start: .zero, duration: duration),
                                          of: sourceVideo, at: .zero)
        }
        // Only add an audio track when the source actually has audio; an empty audio
        // track causes AVAssetExportSession to fail with "Operation Stopped" on silent
        // sources (e.g. synthetic test media).
        if let sourceAudio = audioTracks.first {
            guard let compAudio = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw Error.compositionFailed("Could not create composition audio track")
            }
            try compAudio.insertTimeRange(CMTimeRange(start: .zero, duration: duration),
                                          of: sourceAudio, at: .zero)
        }

        let videoComp = AVMutableVideoComposition(asset: composition,
            applyingCIFiltersWithHandler: { request in
                let output = RedactionFilterGraph.apply(regions: regions, to: request.sourceImage)
                request.finish(with: output, context: nil)
            })
        videoComp.renderSize = size
        videoComp.frameDuration = CMTime(value: 1, timescale: 600)

        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw Error.compositionFailed("Export session creation failed")
        }
        if FileManager.default.fileExists(atPath: outputURL.path) {
            try FileManager.default.removeItem(at: outputURL)
        }
        export.outputURL = outputURL
        export.outputFileType = .mp4
        export.videoComposition = videoComp
        export.shouldOptimizeForNetworkUse = true

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Swift.Error>) in
            export.exportAsynchronously { [weak export] in
                guard let export = export else {
                    continuation.resume(throwing: Error.exportFailed("export session deallocated"))
                    return
                }
                switch export.status {
                case .completed:
                    continuation.resume(returning: ())
                case .failed:
                    continuation.resume(throwing: Error.exportFailed(export.error?.localizedDescription ?? "unknown"))
                case .cancelled:
                    continuation.resume(throwing: Error.exportFailed("cancelled"))
                default:
                    continuation.resume(throwing: Error.exportFailed("unfinished status \(export.status.rawValue)"))
                }
            }
        }
        return outputURL
    }
}
