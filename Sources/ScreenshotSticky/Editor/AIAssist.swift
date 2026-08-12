import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Speech
import Vision
import NaturalLanguage

/// On-device “AI” helpers — no network, no API keys.
enum AIAssist {

    // MARK: - Image

    /// Auto-enhance using Core Image histogram / tone mapping.
    static func autoEnhance(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ci = CIImage(cgImage: cg)
        var current = ci

        // Auto adjust
        let adjustments = current.autoAdjustmentFilters(options: [
            .enhance: true,
            .redEye: false
        ])
        for f in adjustments {
            f.setValue(current, forKey: kCIInputImageKey)
            if let out = f.outputImage { current = out }
        }

        // Mild vibrance-ish via color controls
        let color = CIFilter.colorControls()
        color.inputImage = current
        color.saturation = 1.08
        color.contrast = 1.04
        color.brightness = 0.01
        if let out = color.outputImage { current = out }

        return render(current, extent: ci.extent)
    }

    static func applyFilter(_ image: NSImage, name: String) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ci = CIImage(cgImage: cg)
        guard let filter = CIFilter(name: name) else { return nil }
        filter.setValue(ci, forKey: kCIInputImageKey)
        // common optional keys
        if filter.inputKeys.contains(kCIInputIntensityKey) {
            filter.setValue(0.85, forKey: kCIInputIntensityKey)
        }
        guard let out = filter.outputImage else { return nil }
        return render(out, extent: ci.extent)
    }

    static func adjust(_ image: NSImage, brightness: Float, contrast: Float, saturation: Float) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ci = CIImage(cgImage: cg)
        let f = CIFilter.colorControls()
        f.inputImage = ci
        f.brightness = brightness
        f.contrast = contrast
        f.saturation = saturation
        guard let out = f.outputImage else { return nil }
        return render(out, extent: ci.extent)
    }

    static func blur(_ image: NSImage, radius: Float) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ci = CIImage(cgImage: cg)
        let f = CIFilter.gaussianBlur()
        f.inputImage = ci
        f.radius = radius
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return render(out, extent: ci.extent)
    }

    static func sharpen(_ image: NSImage, amount: Float = 0.5) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let ci = CIImage(cgImage: cg)
        let f = CIFilter.sharpenLuminance()
        f.inputImage = ci
        f.sharpness = amount
        guard let out = f.outputImage else { return nil }
        return render(out, extent: ci.extent)
    }

    /// Suggest short caption-like labels from on-screen text (OCR) + heuristics.
    static func suggestLabels(from image: NSImage) async -> [String] {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return defaultLabels()
        }
        return await withCheckedContinuation { cont in
            let request = VNRecognizeTextRequest { req, _ in
                let texts = (req.results as? [VNRecognizedTextObservation] ?? [])
                    .compactMap { $0.topCandidates(1).first?.string }
                    .filter { $0.count >= 3 && $0.count <= 48 }
                var suggestions = Array(texts.prefix(6))
                if suggestions.isEmpty { suggestions = defaultLabels() }
                // Add generic smart labels
                suggestions.append(contentsOf: ["Bug", "Feature", "TODO", "Important", "Question"])
                cont.resume(returning: Array(Set(suggestions)).prefix(10).map { $0 })
            }
            request.recognitionLevel = .fast
            let handler = VNImageRequestHandler(cgImage: cg, options: [:])
            try? handler.perform([request])
        }
    }

    static func defaultLabels() -> [String] {
        ["Highlight", "Note", "Issue", "Fix", "Ship it", "Review"]
    }

    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private static func render(_ ci: CIImage, extent: CGRect) -> NSImage? {
        let rect = extent.isInfinite ? ci.extent : extent
        guard let cg = ciContext.createCGImage(ci, from: rect) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    // MARK: - Video speech / captions

    static func requestSpeechAuth() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
    }

    /// Transcribe audio track of a video file into timed caption chunks (local Speech).
    static func transcribeCaptions(videoURL: URL) async throws -> [TimedCaption] {
        guard await requestSpeechAuth() else {
            throw CaptureError.recordingFailed("Speech recognition permission denied. Enable Speech Recognition in System Settings.")
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current), recognizer.isAvailable else {
            throw CaptureError.recordingFailed("Speech recognizer unavailable for this locale.")
        }

        // Extract audio to a temp m4a for Speech
        let asset = AVURLAsset(url: videoURL)
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ss-transcribe-\(UUID().uuidString).m4a")
        if FileManager.default.fileExists(atPath: temp.path) {
            try? FileManager.default.removeItem(at: temp)
        }

        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw CaptureError.recordingFailed("Could not extract audio for captions.")
        }
        export.outputURL = temp
        export.outputFileType = .m4a
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            export.exportAsynchronously { c.resume() }
        }
        guard export.status == .completed else {
            // Fallback: try recognizing from original if audio-only extraction fails
            return try await recognizeFile(url: videoURL, recognizer: recognizer)
        }
        defer { try? FileManager.default.removeItem(at: temp) }
        return try await recognizeFile(url: temp, recognizer: recognizer)
    }

    private static func recognizeFile(url: URL, recognizer: SFSpeechRecognizer) async throws -> [TimedCaption] {
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        request.taskHint = .dictation

        return try await withCheckedThrowingContinuation { cont in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    if !finished {
                        finished = true
                        cont.resume(throwing: error)
                    }
                    return
                }
                guard let result, result.isFinal else { return }
                var captions: [TimedCaption] = []
                for seg in result.bestTranscription.segments {
                    let start = Double(seg.timestamp)
                    let dur = Double(seg.duration)
                    let text = seg.substring.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    captions.append(TimedCaption(id: UUID(), start: start, end: start + max(dur, 0.4), text: text))
                }
                // Merge tiny word segments into phrases ~3s
                let merged = mergeCaptions(captions, maxGap: 0.45, maxLen: 48)
                if !finished {
                    finished = true
                    cont.resume(returning: merged)
                }
            }
        }
    }

    private static func mergeCaptions(_ caps: [TimedCaption], maxGap: Double, maxLen: Int) -> [TimedCaption] {
        guard var current = caps.first else { return [] }
        var out: [TimedCaption] = []
        for next in caps.dropFirst() {
            let gap = next.start - current.end
            let combined = current.text + " " + next.text
            if gap <= maxGap && combined.count <= maxLen {
                current.end = next.end
                current.text = combined
            } else {
                out.append(current)
                current = next
            }
        }
        out.append(current)
        return out
    }

    /// Speak text as a temporary voiceover WAV using AVSpeech (offline TTS).
    static func synthesizeVoiceover(text: String, to url: URL) async throws {
        // AVSpeech has no direct file export; use AVAudioEngine is complex.
        // Instead record system? Skip file synth — we use live speech for preview
        // and for export we burn captions. Voiceover from mic is the real path.
        // Provide a simple AI "script" helper only.
        _ = text
        _ = url
        throw CaptureError.recordingFailed("Use Record Voiceover for audio; AI can draft the script text.")
    }

    static func draftVoiceoverScript(from captions: [TimedCaption]) -> String {
        let joined = captions.map(\.text).joined(separator: " ")
        if joined.isEmpty {
            return "In this clip, we walk through the key steps on screen. Note the highlighted areas and next actions."
        }
        // Shorten to ~2 sentences
        let tagger = NLTagger(tagSchemes: [.tokenType])
        tagger.string = joined
        return String(joined.prefix(280))
    }
}

struct TimedCaption: Identifiable, Equatable, Hashable {
    let id: UUID
    var start: Double
    var end: Double
    var text: String
}
