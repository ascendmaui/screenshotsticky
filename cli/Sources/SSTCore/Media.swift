import AppKit
import AVFoundation
import CoreText
import ScreenshotStickyCore

struct ToolResult { let status: Int32; let out: String; let err: String }

@discardableResult
func runTool(_ path: String, _ args: [String], timeout: Double = 300) throws -> ToolResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path); p.arguments = args
    let o = Pipe(), e = Pipe()
    p.standardOutput = o; p.standardError = e
    try p.run()
    let deadline = Date().addingTimeInterval(timeout)
    var outData = Data(), errData = Data()
    let group = DispatchGroup()
    group.enter(); DispatchQueue.global().async { outData = o.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    group.enter(); DispatchQueue.global().async { errData = e.fileHandleForReading.readDataToEndOfFile(); group.leave() }
    while p.isRunning && Date() < deadline { usleep(20_000) }
    if p.isRunning { p.terminate(); throw SSTError(code: .timeout, kind: "timeout", message: "\(path) exceeded \(Int(timeout))s") }
    group.wait()
    return ToolResult(status: p.terminationStatus, out: String(decoding: outData, as: UTF8.self), err: String(decoding: errData, as: UTF8.self))
}

func mediaDuration(_ url: URL) async throws -> Double {
    let a = AVURLAsset(url: url)
    return CMTimeGetSeconds(try await a.load(.duration))
}

// MARK: - TTS narration (free, on-device: macOS `say`)

func synthesize(text: String, voice: String?, rate: Int?, output: URL) throws -> Double {
    try ensureParent(output)
    let txt = FileManager.default.temporaryDirectory.appendingPathComponent("sst-tts-\(UUID().uuidString).txt")
    let aiff = FileManager.default.temporaryDirectory.appendingPathComponent("sst-tts-\(UUID().uuidString).aiff")
    try text.write(to: txt, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: txt); try? FileManager.default.removeItem(at: aiff) }
    var a = ["-o", aiff.path, "-f", txt.path]
    if let v = voice { a += ["-v", v] }
    if let r = rate { a += ["-r", String(r)] }
    let r1 = try runTool("/usr/bin/say", a)
    guard r1.status == 0 else { throw SSTError.failure("say failed: \(r1.err)") }
    try? FileManager.default.removeItem(at: output)
    let r2 = try runTool("/usr/bin/afconvert", ["-f", "m4af", "-d", "aac@44100", aiff.path, output.path])
    guard r2.status == 0 else { throw SSTError.failure("afconvert failed: \(r2.err)") }
    let f = try AVAudioFile(forReading: output)
    return Double(f.length) / f.fileFormat.sampleRate
}

public func cmdSay(_ args: Args) throws -> JSON {
    let text = args.opt("text") ?? args.positionals.joined(separator: " ")
    guard !text.isEmpty else { throw SSTError.usage("say \"text\" [-o out.m4a] [--voice NAME] [--rate WPM]") }
    let out = args.output(default: defaultMediaDir().appendingPathComponent("narration-\(timestamp()).m4a").path)
    let d = try synthesize(text: text, voice: args.opt("voice"), rate: try args.int("rate"), output: out)
    return ["ok": true, "output": out, "seconds": d, "media_seconds": d, "chars": text.count]
}

// MARK: - Title / slide cards rendered with CoreGraphics -> H.264

func renderCard(text: String, subtitle: String?, size: CGSize, background: CGColor, foreground: CGColor) -> CGImage? {
    let w = Int(size.width), h = Int(size.height)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
    ctx.setFillColor(background); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    // subtle accent bar
    ctx.setFillColor(CGColor(red: 0.35, green: 0.55, blue: 1.0, alpha: 1)); ctx.fill(CGRect(x: w / 2 - 80, y: h / 2 - 6 - Int(size.height * 0.02), width: 160, height: 6))
    let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ns
    let para = NSMutableParagraphStyle(); para.alignment = .center
    let fg = NSColor(cgColor: foreground) ?? .white
    let titleFont = NSFont.systemFont(ofSize: size.height * 0.075, weight: .bold)
    let t = NSAttributedString(string: text, attributes: [.font: titleFont, .foregroundColor: fg, .paragraphStyle: para])
    let margin = size.width * 0.1
    let tr = t.boundingRect(with: CGSize(width: size.width - 2 * margin, height: size.height), options: [.usesLineFragmentOrigin])
    t.draw(with: CGRect(x: margin, y: size.height * 0.5 + 10, width: size.width - 2 * margin, height: tr.height), options: [.usesLineFragmentOrigin])
    if let s = subtitle, !s.isEmpty {
        let sf = NSFont.systemFont(ofSize: size.height * 0.035, weight: .regular)
        let st = NSAttributedString(string: s, attributes: [.font: sf, .foregroundColor: fg.withAlphaComponent(0.75), .paragraphStyle: para])
        let sr = st.boundingRect(with: CGSize(width: size.width - 2 * margin, height: size.height), options: [.usesLineFragmentOrigin])
        st.draw(with: CGRect(x: margin, y: size.height * 0.5 - 40 - sr.height, width: size.width - 2 * margin, height: sr.height), options: [.usesLineFragmentOrigin])
    }
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()
}

func writeStillVideo(image: CGImage, duration: Double, size: CGSize, fps: Int32 = 30, output: URL) async throws {
    try ensureParent(output); try? FileManager.default.removeItem(at: output)
    let w = try AVAssetWriter(outputURL: output, fileType: output.pathExtension.lowercased() == "mov" ? .mov : .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height)])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: Int(size.width), kCVPixelBufferHeightKey as String: Int(size.height)])
    w.add(input)
    guard w.startWriting() else { throw SSTError.failure("writer: \(w.error?.localizedDescription ?? "?")") }
    w.startSession(atSourceTime: .zero)
    var pb: CVPixelBuffer?
    CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &pb)
    guard let buf = pb else { throw SSTError.failure("pixel buffer alloc failed") }
    CVPixelBufferLockBaseAddress(buf, [])
    if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buf), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                           bytesPerRow: CVPixelBufferGetBytesPerRow(buf), space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
        ctx.draw(image, in: CGRect(origin: .zero, size: size))
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    let total = max(1, Int((duration * Double(fps)).rounded()))
    for i in 0..<total {
        while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
        adaptor.append(buf, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
    }
    input.markAsFinished()
    w.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 600))
    await w.finishWriting()
    guard w.status == .completed else { throw SSTError.failure("title write: \(w.error?.localizedDescription ?? "?")") }
}

func makeCard(text: String, subtitle: String?, duration: Double, size: CGSize, output: URL, image: URL? = nil) async throws {
    var img: CGImage?
    if let image {
        guard let src = CGImageSourceCreateWithURL(image as CFURL, nil), let raw = CGImageSourceCreateImageAtIndex(src, 0, nil) else { throw SSTError.usage("cannot read image \(image.path)") }
        // letterbox the image onto the canvas
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        ctx.setFillColor(.black); ctx.fill(CGRect(origin: .zero, size: size))
        let s = min(size.width / CGFloat(raw.width), size.height / CGFloat(raw.height))
        let dw = CGFloat(raw.width) * s, dh = CGFloat(raw.height) * s
        ctx.interpolationQuality = .high
        ctx.draw(raw, in: CGRect(x: (size.width - dw) / 2, y: (size.height - dh) / 2, width: dw, height: dh))
        img = ctx.makeImage()
    } else {
        img = renderCard(text: text, subtitle: subtitle, size: size, background: CGColor(red: 0.06, green: 0.07, blue: 0.1, alpha: 1), foreground: .white)
    }
    guard let img else { throw SSTError.failure("render failed") }
    try await writeStillVideo(image: img, duration: duration, size: size, output: output)
}

public func cmdTitle(_ args: Args) async throws -> JSON {
    let text = args.opt("text") ?? args.positionals.joined(separator: " ")
    guard !text.isEmpty || args.opt("image") != nil else { throw SSTError.usage("title --text \"...\" [--subtitle ...] [--duration 3] [--size 1920x1080] [--image png] -o out.mp4") }
    let size = try parseSize(args.opt("size") ?? "1920x1080")
    let d = try args.double("duration") ?? 3
    let out = args.output(default: defaultMediaDir().appendingPathComponent("title-\(timestamp()).mp4").path)
    try await makeCard(text: text, subtitle: args.opt("subtitle"), duration: d, size: size, output: out,
                       image: args.opt("image").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) })
    return ["ok": true, "output": out, "seconds": d, "size": "\(Int(size.width))x\(Int(size.height))"]
}

// MARK: - Stitch + export (AVMutableComposition -> H.264/AAC MP4)

struct ClipSpec {
    var video: URL?
    var audio: [URL]                 // extra audio laid over this clip from its start (narration, mic)
    var includeVideoAudio: Bool
    var duration: Double?            // force duration (extend still / trim); nil = max(video, audio)
}

func fitTransform(natural: CGSize, preferred: CGAffineTransform, render: CGSize) -> CGAffineTransform {
    let oriented = CGRect(origin: .zero, size: natural).applying(preferred)
    let w = abs(oriented.width), h = abs(oriented.height)
    let s = min(render.width / w, render.height / h)
    let tx = (render.width - w * s) / 2, ty = (render.height - h * s) / 2
    // normalise orientation origin, scale, then centre
    return preferred
        .concatenating(CGAffineTransform(translationX: -oriented.minX, y: -oriented.minY))
        .concatenating(CGAffineTransform(scaleX: s, y: s))
        .concatenating(CGAffineTransform(translationX: tx, y: ty))
}

@discardableResult
func composeAndExport(clips: [ClipSpec], output: URL, renderSize: CGSize?, overlay: [URL] = [], preset: String = AVAssetExportPresetHighestQuality) async throws -> Double {
    let comp = AVMutableComposition()
    guard let vTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw SSTError.failure("composition") }
    var aTracks: [AVMutableCompositionTrack] = []
    func audioTrack(_ i: Int) -> AVMutableCompositionTrack {
        while aTracks.count <= i { aTracks.append(comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!) }
        return aTracks[i]
    }
    func pad(_ t: AVMutableCompositionTrack, to time: CMTime) {
        let end = t.timeRange.end.isValid ? t.timeRange.end : .zero
        if CMTimeCompare(end, time) < 0 { t.insertEmptyTimeRange(CMTimeRange(start: end, end: time)) }
    }
    var cursor = CMTime.zero
    var layerSegments: [(CMTime, CGAffineTransform)] = []
    var firstNatural: CGSize?
    var keepAlive: [AVAsset] = []
    for clip in clips {
        var clipDur = CMTime.zero
        var audioIdx = 0
        if let v = clip.video {
            let asset = AVURLAsset(url: v); keepAlive.append(asset)
            guard let src = try await asset.loadTracks(withMediaType: .video).first else { throw SSTError.usage("\(v.lastPathComponent) has no video track") }
            let (nat, pref, tr) = try await src.load(.naturalSize, .preferredTransform, .timeRange)
            if firstNatural == nil { firstNatural = CGRect(origin: .zero, size: nat).applying(pref).size }
            var useDur = tr.duration
            var audioMax = CMTime.zero
            for a in clip.audio { audioMax = CMTimeMaximum(audioMax, try await AVURLAsset(url: a).load(.duration)) }
            let target = clip.duration.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? CMTimeMaximum(useDur, audioMax)
            if CMTimeCompare(useDur, target) > 0 { useDur = target }
            pad(vTrack, to: cursor)
            try vTrack.insertTimeRange(CMTimeRange(start: tr.start, duration: useDur), of: src, at: cursor)
            if CMTimeCompare(useDur, target) < 0 {
                // freeze last frame: stretch the final 1/30 s to cover the remaining time
                let last = CMTimeRange(start: CMTimeAdd(cursor, CMTimeSubtract(useDur, CMTime(value: 1, timescale: 30))), duration: CMTime(value: 1, timescale: 30))
                vTrack.scaleTimeRange(last, toDuration: CMTimeAdd(CMTimeSubtract(target, useDur), CMTime(value: 1, timescale: 30)))
            }
            layerSegments.append((cursor, pref.isIdentity && renderSize == nil ? .identity : fitTransform(natural: nat, preferred: pref, render: renderSize ?? CGRect(origin: .zero, size: nat).applying(pref).size)))
            if clip.includeVideoAudio, let srcA = try await asset.loadTracks(withMediaType: .audio).first {
                let t = audioTrack(audioIdx); pad(t, to: cursor)
                try t.insertTimeRange(CMTimeRange(start: tr.start, duration: CMTimeMinimum(useDur, target)), of: srcA, at: cursor)
                audioIdx += 1
            }
            clipDur = target
        }
        for a in clip.audio {
            let asset = AVURLAsset(url: a); keepAlive.append(asset)
            guard let srcA = try await asset.loadTracks(withMediaType: .audio).first else { continue }
            let tr = try await srcA.load(.timeRange)
            let t = audioTrack(audioIdx); pad(t, to: cursor)
            let dur = clip.video == nil ? tr.duration : CMTimeMinimum(tr.duration, clipDur)
            try t.insertTimeRange(CMTimeRange(start: tr.start, duration: dur), of: srcA, at: cursor)
            audioIdx += 1
            if clip.video == nil { clipDur = CMTimeMaximum(clipDur, dur) }
        }
        cursor = CMTimeAdd(cursor, clipDur)
    }
    for o in overlay {
        // continuous track (e.g. one narration over a whole stitch), clipped to the timeline
        let oAsset = AVURLAsset(url: o)  // must stay alive until insert completes
        guard let srcA = try await oAsset.loadTracks(withMediaType: .audio).first else { continue }
        let tr = try await srcA.load(.timeRange)
        let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try t.insertTimeRange(CMTimeRange(start: tr.start, duration: CMTimeMinimum(tr.duration, cursor)), of: srcA, at: .zero)
        keepAlive.append(oAsset)
    }
    let render = renderSize ?? firstNatural ?? CGSize(width: 1920, height: 1080)
    let vc = AVMutableVideoComposition()
    vc.renderSize = CGSize(width: Int(render.width) & ~1, height: Int(render.height) & ~1)
    vc.frameDuration = CMTime(value: 1, timescale: 30)
    let instr = AVMutableVideoCompositionInstruction()
    instr.timeRange = CMTimeRange(start: .zero, duration: cursor)
    instr.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
    let li = AVMutableVideoCompositionLayerInstruction(assetTrack: vTrack)
    for (t, x) in layerSegments { li.setTransform(x, at: t) }
    instr.layerInstructions = [li]
    vc.instructions = [instr]

    try ensureParent(output); try? FileManager.default.removeItem(at: output)
    guard let ex = AVAssetExportSession(asset: comp, presetName: preset) else { throw SSTError.failure("export session") }
    ex.videoComposition = vc
    ex.outputURL = output
    ex.outputFileType = output.pathExtension.lowercased() == "mov" ? .mov : .mp4
    ex.shouldOptimizeForNetworkUse = true
    await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in ex.exportAsynchronously { c.resume() } }
    _ = keepAlive.count
    guard ex.status == .completed else {
        let dbg = comp.tracks.map { "\($0.mediaType.rawValue)#\($0.trackID) [\($0.timeRange.start.seconds), \($0.timeRange.end.seconds)] segs=\($0.segments.count)" }.joined(separator: "; ")
        Out.log("export debug: comp=\(comp.duration.seconds)s instr=\(instr.timeRange.duration.seconds)s tracks: \(dbg)")
        throw SSTError.failure("export failed: \((ex.error as NSError?).map { "\($0.localizedDescription) (\($0.code)); \(String(describing: $0.userInfo[NSUnderlyingErrorKey]))" } ?? "status \(ex.status.rawValue)")")
    }
    return CMTimeGetSeconds(cursor)
}

public func cmdStitch(_ args: Args) async throws -> JSON {
    let inputs = args.positionals.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
    guard !inputs.isEmpty else { throw SSTError.usage("stitch a.mp4 b.mov ... [--audio narration.m4a] [--size 1920x1080] -o out.mp4") }
    for i in inputs where !FileManager.default.fileExists(atPath: i.path) { throw SSTError.usage("missing input \(i.path)") }
    let clips = inputs.map { ClipSpec(video: $0, audio: [], includeVideoAudio: true, duration: nil) }
    let overlay = args.opt("audio").map { [URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath)] } ?? []
    let size = try parseSize(args.opt("size") ?? "1920x1080")
    let out = args.output(default: defaultMediaDir().appendingPathComponent("stitched-\(timestamp()).mp4").path)
    let d = try await composeAndExport(clips: clips, output: out, renderSize: size, overlay: overlay)
    return ["ok": true, "output": out, "seconds": d, "inputs": inputs.count, "media_seconds": d]
}

/// YouTube-ready export: 1920x1080 (letterboxed), H.264 + AAC, faststart MP4.
public func cmdExport(_ args: Args) async throws -> JSON {
    guard let inp = args.positionals.first else { throw SSTError.usage("export in.mov [--size 1920x1080] -o out.mp4") }
    let input = URL(fileURLWithPath: (inp as NSString).expandingTildeInPath)
    let size = try parseSize(args.opt("size") ?? "1920x1080")
    let out = args.output(default: input.deletingPathExtension().appendingPathExtension("youtube.mp4").path)
    let d = try await composeAndExport(clips: [ClipSpec(video: input, audio: [], includeVideoAudio: true, duration: nil)], output: out, renderSize: size)
    var r = try await probe(out); r["ok"] = true; r["media_seconds"] = d
    return r
}

func probe(_ url: URL) async throws -> JSON {
    let a = AVURLAsset(url: url)
    let d = CMTimeGetSeconds(try await a.load(.duration))
    var tracks: [JSON] = []
    for t in try await a.load(.tracks) {
        let (fd, rate, size) = try await t.load(.formatDescriptions, .nominalFrameRate, .naturalSize)
        let codec = fd.first.map { CMFormatDescriptionGetMediaSubType($0) }.map { c -> String in
            let b = [UInt8((c >> 24) & 0xff), UInt8((c >> 16) & 0xff), UInt8((c >> 8) & 0xff), UInt8(c & 0xff)]
            return String(bytes: b, encoding: .ascii) ?? "\(c)" } ?? "?"
        var j: JSON = ["type": t.mediaType.rawValue, "codec": codec.trimmingCharacters(in: .whitespaces)]
        if let title = await MultiTrackRecordingWriter.readTrackTitle(from: t) { j["title"] = title }
        if t.mediaType == .video { j["width"] = Int(size.width); j["height"] = Int(size.height); j["fps"] = Double(rate) }
        tracks.append(j)
    }
    let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    return ["output": url, "seconds": d, "bytes": bytes, "tracks": tracks]
}

public func cmdProbe(_ args: Args) async throws -> JSON {
    guard let p = args.positionals.first else { throw SSTError.usage("probe file") }
    var r = try await probe(URL(fileURLWithPath: (p as NSString).expandingTildeInPath)); r["ok"] = true; return r
}
