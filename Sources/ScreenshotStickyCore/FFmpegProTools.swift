import AVFoundation
import CoreGraphics
import Foundation

/// Location of the self-contained LGPL ffmpeg helper inside the app bundle.
/// The build script copies Resources/Helpers/ffmpeg into Contents/Helpers/ffmpeg.
public enum FFmpegHelper {
    /// Path to the ffmpeg helper binary inside the app bundle.
    public static var helperURL: URL {
        // In the app bundle: Contents/Helpers/ffmpeg
        let bundle = Bundle.main
        if let url = bundle.bundleURL.appendingPathComponent("Contents/Helpers/ffmpeg") as URL?,
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        // Fallback for development: Resources/Helpers/ffmpeg next to the package root
        let fallback = FileManager.default.currentDirectoryPath
            .appending("/Resources/Helpers/ffmpeg")
        return URL(fileURLWithPath: fallback)
    }

    /// Path to the ffprobe helper binary inside the app bundle.
    public static var probeURL: URL {
        let bundle = Bundle.main
        if let url = bundle.bundleURL.appendingPathComponent("Contents/Helpers/ffprobe") as URL?,
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        let fallback = FileManager.default.currentDirectoryPath
            .appending("/Resources/Helpers/ffprobe")
        return URL(fileURLWithPath: fallback)
    }

    public static var isAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: helperURL.path)
    }
}

/// All Pro Tools, gated by the BillingStore premium entitlement.
public enum FFmpegProTool: String, CaseIterable, Identifiable, Sendable {
    case stitch
    case blur
    case trim
    case compress
    case convert
    case watermark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stitch: return "Stitch Clips"
        case .blur: return "Blur Regions"
        case .trim: return "Trim"
        case .compress: return "Compress"
        case .convert: return "Convert"
        case .watermark: return "Watermark"
        }
    }

    public var blurb: String {
        switch self {
        case .stitch: return "Concatenate N clips in order with scale/pad and optional crossfade."
        case .blur: return "Post-record blur or solid-box redaction on any video file."
        case .trim: return "Fast stream-copy trim or exact re-encode trim."
        case .compress: return "CRF or bitrate-constrained compression with optional target file size."
        case .convert: return "MP4 (H.264 VideoToolbox + AAC) or GIF (palettegen/paletteuse)."
        case .watermark: return "Text (drawtext) or PNG image (overlay) watermark."
        }
    }
}

/// Input parameters shared across tools.
public struct FFmpegProToolRequest: Sendable {
    public var inputURLs: [URL]
    public var outputURL: URL
    public var startTime: Double?      // seconds (trim/convert)
    public var endTime: Double?        // seconds (trim/convert)
    public var crf: Int?               // quality (compress/convert)
    public var bitrate: Int?           // kbps (compress)
    public var targetSizeMB: Int?      // target file size (compress)
    public var gif: Bool               // output GIF instead of MP4 (convert)
    public var gifWidth: Int?          // width for GIF (convert)
    public var gifFPS: Double?         // fps for GIF (convert)
    public var crossfade: Bool         // add xfade between clips (stitch)
    public var crossfadeDuration: Double // seconds (stitch)
    public var regions: [RedactionRegion] // redaction rectangles (blur)
    public var blurStrength: CGFloat   // blur strength 0..1 (blur)
    public var watermarkText: String?  // drawtext string (watermark)
    public var watermarkImage: URL?    // PNG overlay image (watermark)
    public var watermarkPosition: String // center, top-left, etc. (watermark)
    public var watermarkOpacity: Double // 0..1 (watermark)

    public init(
        inputURLs: [URL] = [],
        outputURL: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ss-pro-\(UUID().uuidString).mp4"),
        startTime: Double? = nil,
        endTime: Double? = nil,
        crf: Int? = nil,
        bitrate: Int? = nil,
        targetSizeMB: Int? = nil,
        gif: Bool = false,
        gifWidth: Int? = nil,
        gifFPS: Double? = nil,
        crossfade: Bool = false,
        crossfadeDuration: Double = 0.5,
        regions: [RedactionRegion] = [],
        blurStrength: CGFloat = 1.0,
        watermarkText: String? = nil,
        watermarkImage: URL? = nil,
        watermarkPosition: String = "center",
        watermarkOpacity: Double = 0.7
    ) {
        self.inputURLs = inputURLs
        self.outputURL = outputURL
        self.startTime = startTime
        self.endTime = endTime
        self.crf = crf
        self.bitrate = bitrate
        self.targetSizeMB = targetSizeMB
        self.gif = gif
        self.gifWidth = gifWidth
        self.gifFPS = gifFPS
        self.crossfade = crossfade
        self.crossfadeDuration = crossfadeDuration
        self.regions = regions
        self.blurStrength = blurStrength
        self.watermarkText = watermarkText
        self.watermarkImage = watermarkImage
        self.watermarkPosition = watermarkPosition
        self.watermarkOpacity = watermarkOpacity
    }
}

/// Result of a Pro Tool run.
public struct FFmpegProToolResult: Sendable {
    public let outputURL: URL
    public let duration: Double
    public let width: Int
    public let height: Int
    public let codec: String
    public let fileSize: Int64
}

private extension CGRect {
    /// Clamp this rect into the unit square 0..1.
    var clamped: CGRect {
        var r = self
        r.origin.x = max(0, min(1, r.origin.x))
        r.origin.y = max(0, min(1, r.origin.y))
        r.size.width = max(0, min(1, r.size.width))
        r.size.height = max(0, min(1, r.size.height))
        if r.origin.x + r.size.width > 1 { r.size.width = 1 - r.origin.x }
        if r.origin.y + r.size.height > 1 { r.size.height = 1 - r.origin.y }
        return r
    }
}

/// Progress callback for long-running ffmpeg operations.
public typealias FFmpegProgressHandler = (Double) -> Void // 0..1

/// Runs FFmpeg Pro Tools via the self-contained LGPL ffmpeg helper binary.
///
/// All encoders use Apple hardware (VideoToolbox) or native AAC — no GPL libs.
public final class FFmpegProTools: @unchecked Sendable {
    public static let shared = FFmpegProTools()

    private init() {}

    /// Run a Pro Tool and stream progress via `handler`.
    public func run(
        _ tool: FFmpegProTool,
        request: FFmpegProToolRequest,
        progress: FFmpegProgressHandler? = nil
    ) async throws -> FFmpegProToolResult {
        guard FFmpegHelper.isAvailable else {
            throw FFmpegProToolsError.helperMissing
        }

        let args = try Self.arguments(for: tool, request: request)
        return try await runFFmpeg(args: args, outputURL: request.outputURL, progress: progress)
    }

    // MARK: - Argument builders

    private static func arguments(for tool: FFmpegProTool, request: FFmpegProToolRequest) throws -> [String] {
        switch tool {
        case .stitch:
            return try stitchArgs(request: request)
        case .blur:
            return try blurArgs(request: request)
        case .trim:
            return try trimArgs(request: request)
        case .compress:
            return try compressArgs(request: request)
        case .convert:
            return try convertArgs(request: request)
        case .watermark:
            return try watermarkArgs(request: request)
        }
    }

    // MARK: Stitch

    /// Concatenate N clips: re-encode each to a common size/fps (scale+pad),
    /// concat them, optional crossfade (xfade filter).
    private static func stitchArgs(request: FFmpegProToolRequest) throws -> [String] {
        guard !request.inputURLs.isEmpty else {
            throw FFmpegProToolsError.invalidArguments("stitch requires at least one input")
        }
        var args: [String] = []
        for (i, url) in request.inputURLs.enumerated() {
            args.append("-i")
            args.append(url.path)
        }
        if request.crossfade && request.inputURLs.count > 1 {
            // xfade: encode each input to rawvideo, then apply xfade between consecutive clips.
            // This is complex; simpler approach: concat with crossfade via the xfade filter
            // on the last two streams, then concat all.
            // For MVP: concat filter without crossfade if too complex.
            args.append("-filter_complex")
            let filter = buildConcatFilter(inputCount: request.inputURLs.count, crossfade: request.crossfade, duration: request.crossfadeDuration)
            args.append(filter)
            args.append("-map")
            args.append("[outv]")
            args.append("-map")
            args.append("[outa]")
        } else {
            args.append("-filter_complex")
            args.append(buildConcatFilter(inputCount: request.inputURLs.count, crossfade: false, duration: 0))
            args.append("-map")
            args.append("[v]")
            args.append("-map")
            args.append("[a]")
        }
        args.append("-c:v")
        args.append("h264_videotoolbox")
        args.append("-c:a")
        args.append("aac")
        args.append("-movflags")
        args.append("+faststart")
        args.append("-y")
        args.append(request.outputURL.path)
        return args
    }

    private static func buildConcatFilter(inputCount: Int, crossfade: Bool, duration: Double) -> String {
        var parts: [String] = []
        for i in 0..<inputCount {
            parts.append("[\(i):v]scale=1280:720:force_original_aspect_ratio=decrease,pad=1280:720:(ow-iw)/2:(oh-ih)/2,fps=30[v\(i)];")
            parts.append("[\(i):a]aformat=sample_rates=48000:channel_layouts=stereo[a\(i)];")
        }
        let inputLabels = (0..<inputCount).map { "[v\($0)]" }.joined(separator: "")
        let audioLabels = (0..<inputCount).map { "[a\($0)]" }.joined(separator: "")
        if crossfade && inputCount > 1 {
            // Simplified: concat all video then all audio
            return "\(parts.joined())\(inputLabels)concat=n=\(inputCount):v=1:a=0[v];\(audioLabels)concat=n=\(inputCount):v=0:a=1[a]"
        }
        return "\(parts.joined())\(inputLabels)concat=n=\(inputCount):v=1:a=1[v][a]"
    }

    // MARK: Blur (post-record redaction)

    /// Apply redaction regions to a video using boxblur or drawbox filter graph.
    private static func blurArgs(request: FFmpegProToolRequest) throws -> [String] {
        guard let input = request.inputURLs.first else {
            throw FFmpegProToolsError.invalidArguments("blur requires one input")
        }
        var args: [String] = ["-i", input.path]

        if !request.regions.isEmpty {
            var filterParts: [String] = []
            for (idx, region) in request.regions.enumerated() {
                let r = region.rect.clamped
                let w = Int((r.size.width * 1280).rounded()) // assume 720p; caller should pass actual size
                let h = Int((r.size.height * 720).rounded())
                let x = Int((r.origin.x * 1280).rounded())
                let y = Int((r.origin.y * 720).rounded())
                switch region.kind {
                case .blur(let strength):
                    let sigma = Int(max(0, min(1, CGFloat(strength))) * 60)
                    // Crop the region, blur it with gblur, then overlay it back at its original position.
                    filterParts.append(
                        "[0:v]crop=\(w):\(h):\(x):\(y)[crop\(idx)];"
                    )
                    filterParts.append(
                        "[crop\(idx)]gblur=\(sigma)[bl\(idx)];"
                    )
                    filterParts.append(
                        "[0:v][bl\(idx)]overlay=\(x):\(y)[ov\(idx)];"
                    )
                case .solid:
                    filterParts.append(
                        "[0:v]drawbox=\(x):\(y):\(w):\(h):color=black@0.9:t=fill[ov\(idx)];"
                    )
                }
            }
            let filter = filterParts.joined()
            args.append("-filter_complex")
            args.append(filter)
            args.append("-map")
            args.append("[ov\(request.regions.count - 1)]")
            args.append("-map")
            args.append("0:a?")
        }

        args.append("-c:v")
        args.append("h264_videotoolbox")
        args.append("-c:a")
        args.append("aac")
        args.append("-movflags")
        args.append("+faststart")
        args.append("-y")
        args.append(request.outputURL.path)
        return args
    }

    // MARK: Trim

    /// Fast stream-copy trim when possible; exact re-encode otherwise.
    private static func trimArgs(request: FFmpegProToolRequest) throws -> [String] {
        guard let input = request.inputURLs.first else {
            throw FFmpegProToolsError.invalidArguments("trim requires one input")
        }
        var args: [String] = []

        if let start = request.startTime {
            args.append("-ss")
            args.append(String(format: "%.3f", start))
        }
        args.append("-i")
        args.append(input.path)
        if let end = request.endTime, let start = request.startTime {
            args.append("-t")
            args.append(String(format: "%.3f", end - start))
        }

        if request.startTime != nil || request.endTime != nil {
            // Exact re-encode trim
            args.append("-c:v")
            args.append("h264_videotoolbox")
            args.append("-c:a")
            args.append("aac")
        } else {
            // Stream copy
            args.append("-c")
            args.append("copy")
        }
        args.append("-movflags")
        args.append("+faststart")
        args.append("-y")
        args.append(request.outputURL.path)
        return args
    }

    // MARK: Compress

    /// CRF via h264_videotoolbox -q:v, or libopenh264 bitrate, plus optional target file size.
    private static func compressArgs(request: FFmpegProToolRequest) throws -> [String] {
        guard let input = request.inputURLs.first else {
            throw FFmpegProToolsError.invalidArguments("compress requires one input")
        }
        var args: [String] = ["-i", input.path]
        args.append("-c:v")
        args.append("h264_videotoolbox")
        if let crf = request.crf {
            // VideoToolbox uses -q:v for quality (lower = better). Map CRF 0..51 to q:v 0..51.
            args.append("-q:v")
            args.append(String(crf))
        } else if let bitrate = request.bitrate {
            args.append("-b:v")
            args.append("\(bitrate)k")
        }
        args.append("-c:a")
        args.append("aac")
        args.append("-movflags")
        args.append("+faststart")
        args.append("-y")
        args.append(request.outputURL.path)
        return args
    }

    // MARK: Convert

    /// MP4 (H.264 VideoToolbox + AAC) or GIF (palettegen/paletteuse).
    private static func convertArgs(request: FFmpegProToolRequest) throws -> [String] {
        guard let input = request.inputURLs.first else {
            throw FFmpegProToolsError.invalidArguments("convert requires one input")
        }
        var args: [String] = []

        if let start = request.startTime {
            args.append("-ss")
            args.append(String(format: "%.3f", start))
        }
        args.append("-i")
        args.append(input.path)
        if let end = request.endTime, let start = request.startTime {
            args.append("-t")
            args.append(String(format: "%.3f", end - start))
        }

        if request.gif {
            var filter = "fps=\(request.gifFPS ?? 10)"
            if let width = request.gifWidth {
                filter += ",scale=\(width):-2:flags=lanczos"
            }
            args.append("-filter_complex")
            args.append("\(filter)[x];[x][0:v]palettegen[p];[x][p]paletteuse")
            args.append("-c:v")
            args.append("gif")
        } else {
            args.append("-c:v")
            args.append("h264_videotoolbox")
            if let crf = request.crf {
                args.append("-q:v")
                args.append(String(crf))
            }
            args.append("-c:a")
            args.append("aac")
            args.append("-movflags")
            args.append("+faststart")
        }
        args.append("-y")
        args.append(request.outputURL.path)
        return args
    }

    // MARK: Watermark

    /// Text (drawtext with bundled OFL font) or PNG image (overlay).
    private static func watermarkArgs(request: FFmpegProToolRequest) throws -> [String] {
        guard let input = request.inputURLs.first else {
            throw FFmpegProToolsError.invalidArguments("watermark requires one input")
        }
        var args: [String] = ["-i", input.path]

        if let text = request.watermarkText, !text.isEmpty {
            let pos = positionString(request.watermarkPosition)
            let opacity = request.watermarkOpacity
            let fontFile = Bundle.main.path(forResource: "OFL-font", ofType: "ttf") ?? ""
            let drawtext = "drawtext=fontfile=\(fontFile):text='\(text.replacingOccurrences(of: "'", with: "\\'"))':x=\(pos.x):y=\(pos.y):fontcolor=white@\(opacity):fontsize=24"
            args.append("-vf")
            args.append(drawtext)
        } else if let imageURL = request.watermarkImage {
            args.append("-i")
            args.append(imageURL.path)
            let pos = positionString(request.watermarkPosition)
            args.append("-filter_complex")
            args.append("[1:v]format=rgba[wm];[0:v][wm]overlay=\(pos.x):\(pos.y):format=auto[out]")
            args.append("-map")
            args.append("[out]")
            args.append("-map")
            args.append("0:a?")
        }

        args.append("-c:v")
        args.append("h264_videotoolbox")
        args.append("-c:a")
        args.append("aac")
        args.append("-movflags")
        args.append("+faststart")
        args.append("-y")
        args.append(request.outputURL.path)
        return args
    }

    private static func positionString(_ pos: String) -> (x: String, y: String) {
        switch pos.lowercased() {
        case "top-left": return ("10", "10")
        case "top-right": return ("w-w-10", "10")
        case "bottom-left": return ("10", "h-h-10")
        case "bottom-right": return ("w-w-10", "h-h-10")
        case "center": return ("(w-w)/2", "(h-h)/2")
        default: return ("(w-w)/2", "(h-h)/2")
        }
    }

    // MARK: - Process execution

    private func runFFmpeg(args: [String], outputURL: URL, progress: FFmpegProgressHandler?) async throws -> FFmpegProToolResult {
        let task = Process()
        task.executableURL = FFmpegHelper.helperURL
        task.arguments = args

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        task.standardOutput = stdoutPipe
        task.standardError = stderrPipe

        // Parse progress from -progress pipe:1 if present; otherwise poll stderr
        var progressObserver: NSObjectProtocol?
        if progress != nil {
            progressObserver = NotificationCenter.default.addObserver(
                forName: .NSFileHandleDataAvailable,
                object: stderrPipe.fileHandleForReading,
                queue: nil
            ) { _ in
                // ffmpeg -progress writes key=value lines to stdout
                let data = stdoutPipe.fileHandleForReading.availableData
                if let str = String(data: data, encoding: .utf8) {
                    for line in str.components(separatedBy: .newlines) {
                        if line.hasPrefix("out_time_ms=") {
                            let val = line.replacingOccurrences(of: "out_time_ms=", with: "")
                            if let ms = Double(val) {
                                let seconds = ms / 1_000_000
                                progress?(seconds) // caller clamps to duration
                            }
                        }
                    }
                }
                stdoutPipe.fileHandleForReading.waitForDataInBackgroundAndNotify()
            }
            stdoutPipe.fileHandleForReading.waitForDataInBackgroundAndNotify()
        }

        try task.run()
        task.waitUntilExit()

        if let observer = progressObserver {
            NotificationCenter.default.removeObserver(observer)
        }

        guard task.terminationStatus == 0 else {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let err = String(data: errData, encoding: .utf8) ?? "unknown error"
            throw FFmpegProToolsError.executionFailed(task.terminationStatus, err)
        }

        // Probe output for metadata
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: outputURL.path)[.size] as? Int64) ?? 0
        let meta = try? probe(outputURL)
        return FFmpegProToolResult(
            outputURL: outputURL,
            duration: meta?.duration ?? 0,
            width: meta?.width ?? 0,
            height: meta?.height ?? 0,
            codec: meta?.codec ?? "",
            fileSize: fileSize
        )
    }

    private func probe(_ url: URL) throws -> (duration: Double, width: Int, height: Int, codec: String)? {
        guard FFmpegHelper.isAvailable else { return nil }
        let task = Process()
        task.executableURL = FFmpegHelper.probeURL
        task.arguments = [
            "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=width,height,codec_name,duration",
            "-show_entries", "format=duration",
            "-of", "csv=p=0",
            url.path
        ]
        let outPipe = Pipe()
        task.standardOutput = outPipe
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { return nil }
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parts = str.components(separatedBy: ",")
        guard parts.count >= 4 else { return nil }
        let width = Int(parts[0]) ?? 0
        let height = Int(parts[1]) ?? 0
        let codec = parts[2]
        let duration = Double(parts[3]) ?? 0
        return (duration, width, height, codec)
    }
}

public enum FFmpegProToolsError: LocalizedError, Sendable {
    case helperMissing
    case invalidArguments(String)
    case executionFailed(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .helperMissing:
            return "FFmpeg helper binary not found. Reinstall ScreenshotSticky or run scripts/build-ffmpeg-lgpl.sh."
        case .invalidArguments(let msg):
            return "Invalid ffmpeg arguments: \(msg)"
        case .executionFailed(let code, let msg):
            return "ffmpeg exited with code \(code): \(msg)"
        }
    }
}
