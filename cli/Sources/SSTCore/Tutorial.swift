import AVFoundation
import Foundation

/// `sst tutorial script.json [-o out.mp4] [--fallback-slides] [--plan]`
///
/// Script format (JSON):
/// {
///   "title": "How to ...", "voice": "Samantha", "rate": 185, "size": "1920x1080", "output": "~/Movies/x.mp4",
///   "segments": [
///     {"type": "title",  "text": "Big title", "subtitle": "small", "duration": 3, "narration": "optional"},
///     {"type": "slide",  "text": "Key point", "narration": "Spoken over the card"},
///     {"type": "image",  "path": "shot.png", "narration": "..."},
///     {"type": "screen", "narration": "...", "region": "0,0,1280,800" | "window": 123 | "app": "com.apple.TextEdit" | "display": 1,
///                         "actions": [{"run": "open -a TextEdit", "timeout": 20}, {"wait": 1.5}, {"open": "https://..."}],
///                         "min_duration": 4, "pad": 0.6, "system_audio": false},
///     {"type": "clip",   "path": "existing.mov", "narration": "optional", "keep_audio": true}
///   ]
/// }
/// Narration is synthesized on-device with macOS `say` (free). Each segment lasts max(narration+pad, min_duration, actions).
struct TutorialScript: Decodable {
    struct Action: Decodable { let run: String?; let wait: Double?; let open: String?; let timeout: Double? }
    struct Segment: Decodable {
        let type: String
        let text: String?; let subtitle: String?; let narration: String?
        let duration: Double?; let min_duration: Double?; let pad: Double?
        let path: String?; let region: String?; let window: Int?; let app: String?; let display: Int?
        let actions: [Action]?; let system_audio: Bool?; let keep_audio: Bool?; let voice: String?
    }
    let title: String?
    let voice: String?; let rate: Int?; let size: String?; let output: String?
    let segments: [Segment]
}

public func cmdTutorial(_ args: Args) async throws -> JSON {
    guard let path = args.positionals.first else { throw SSTError.usage("tutorial script.json [-o out.mp4] [--fallback-slides] [--plan]") }
    let scriptURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    let script: TutorialScript
    do { script = try JSONDecoder().decode(TutorialScript.self, from: Data(contentsOf: scriptURL)) }
    catch { throw SSTError.usage("bad script \(scriptURL.lastPathComponent): \(error)") }
    let size = try parseSize(script.size ?? args.opt("size") ?? "1920x1080")
    let out = args.opt("output").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        ?? script.output.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, relativeTo: scriptURL.deletingLastPathComponent()).standardizedFileURL }
        ?? defaultMediaDir().appendingPathComponent("tutorial-\(timestamp()).mp4")
    let work = out.deletingPathExtension().appendingPathExtension("parts")
    let screenOK = Permissions.screen()
    let fallback = args.has("fallback-slides")
    let needsScreen = script.segments.contains { $0.type == "screen" }

    if args.has("plan") {
        return ["ok": true, "plan": script.segments.enumerated().map { i, s in
            ["index": i, "type": s.type, "narration_chars": s.narration?.count ?? 0,
             "will_record_screen": s.type == "screen" && screenOK,
             "fallback_to_slide": s.type == "screen" && !screenOK && fallback] },
                "output": out, "size": "\(Int(size.width))x\(Int(size.height))", "screen_permission": screenOK]
    }
    if needsScreen && !screenOK && !fallback { throw SSTError.permission("Screen Recording") }
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

    var clips: [ClipSpec] = []
    var report: [JSON] = []
    var srt: [(Double, Double, String)] = []
    var t0 = 0.0
    for (i, seg) in script.segments.enumerated() {
        let segStart = Date()
        var narr: URL? = nil
        var narrD = 0.0
        if let n = seg.narration, !n.isEmpty {
            let u = work.appendingPathComponent(String(format: "%02d-narration.m4a", i))
            narrD = try synthesize(text: n, voice: seg.voice ?? script.voice, rate: script.rate, output: u)
            narr = u
        }
        let pad = seg.pad ?? 0.6
        let base = max(narrD > 0 ? narrD + pad : 0, seg.min_duration ?? 0)
        var kind = seg.type
        if kind == "screen" && !screenOK { kind = "slide" }
        var clip: ClipSpec
        switch kind {
        case "title", "slide":
            let d = max(base, seg.duration ?? (kind == "title" ? 3 : 4))
            let u = work.appendingPathComponent(String(format: "%02d-%@.mp4", i, kind))
            let text = seg.text ?? (seg.type == "screen" ? "[screen segment: recording permission missing]" : "")
            try await makeCard(text: text, subtitle: seg.subtitle ?? (seg.type == "screen" ? seg.narration : nil), duration: d, size: size, output: u)
            clip = ClipSpec(video: u, audio: narr.map { [$0] } ?? [], includeVideoAudio: false, duration: d)
        case "image":
            guard let p = seg.path else { throw SSTError.usage("segment \(i): image needs path") }
            let d = max(base, seg.duration ?? 4)
            let u = work.appendingPathComponent(String(format: "%02d-image.mp4", i))
            try await makeCard(text: "", subtitle: nil, duration: d, size: size, output: u,
                               image: URL(fileURLWithPath: (p as NSString).expandingTildeInPath, relativeTo: scriptURL.deletingLastPathComponent()))
            clip = ClipSpec(video: u, audio: narr.map { [$0] } ?? [], includeVideoAudio: false, duration: d)
        case "clip":
            guard let p = seg.path else { throw SSTError.usage("segment \(i): clip needs path") }
            let u = URL(fileURLWithPath: (p as NSString).expandingTildeInPath, relativeTo: scriptURL.deletingLastPathComponent()).standardizedFileURL
            clip = ClipSpec(video: u, audio: narr.map { [$0] } ?? [], includeVideoAudio: seg.keep_audio ?? true, duration: seg.duration)
        case "screen":
            var raw: [String] = []
            if let r = seg.region { raw += ["--region", r] }
            if let w = seg.window { raw += ["--window", String(w)] }
            if let a = seg.app { raw += ["--app", a] }
            if let d = seg.display { raw += ["--display", String(d)] }
            if seg.system_audio == true { raw.append("--system-audio") }
            let recArgs = try Args(raw)
            let u = work.appendingPathComponent(String(format: "%02d-screen.mov", i))
            let actions = seg.actions ?? []
            let target = base
            let r = try await recordScreen(args: recArgs, output: u, duration: 0, stop: nil, stopFile: nil, during: {
                let start = Date()
                for a in actions {
                    if let w = a.wait { try await Task.sleep(nanoseconds: UInt64(w * 1e9)) }
                    if let cmd = a.run {
                        let res = try runTool("/bin/zsh", ["-c", cmd], timeout: a.timeout ?? 60)
                        if res.status != 0 { throw SSTError.failure("segment \(i) action `\(cmd)` exited \(res.status): \(res.err.prefix(300))") }
                    }
                    if let o = a.open { _ = try runTool("/usr/bin/open", [o], timeout: a.timeout ?? 30) }
                }
                let left = target - Date().timeIntervalSince(start)
                if left > 0 { try await Task.sleep(nanoseconds: UInt64(left * 1e9)) }
            })
            clip = ClipSpec(video: r.output, audio: narr.map { [$0] } ?? [], includeVideoAudio: seg.system_audio == true, duration: nil)
        default:
            throw SSTError.usage("segment \(i): unknown type \(seg.type)")
        }
        clips.append(clip)
        let clipLen: Double
        if let d = clip.duration { clipLen = d } else {
            var m = clip.video != nil ? try await mediaDuration(clip.video!) : 0
            if let n = narr { m = max(m, try await mediaDuration(n)) }
            clipLen = m
        }
        if let n = seg.narration, !n.isEmpty { srt.append((t0, t0 + max(0.5, min(narrD, clipLen)), n)) }
        report.append(["index": i, "type": seg.type, "rendered_as": kind, "seconds": clipLen, "narration_seconds": narrD,
                       "build_ms": Int(Date().timeIntervalSince(segStart) * 1000)])
        t0 += clipLen
    }
    let total = try await composeAndExport(clips: clips, output: out, renderSize: size)
    // YouTube-ready captions from the narration the agent wrote.
    let srtURL = out.deletingPathExtension().appendingPathExtension("srt")
    func ts(_ s: Double) -> String { let ms = Int((s * 1000).rounded()); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000) }
    try srt.enumerated().map { "\($0.offset + 1)\n\(ts($0.element.0)) --> \(ts($0.element.1))\n\($0.element.2)\n" }.joined(separator: "\n")
        .write(to: srtURL, atomically: true, encoding: .utf8)
    var final = try await probe(out)
    final["ok"] = true
    final["captions"] = srtURL
    final["segments"] = report
    final["title"] = script.title ?? ""
    final["screen_permission"] = screenOK
    final["fallback_used"] = needsScreen && !screenOK
    final["media_seconds"] = total
    final["parts_dir"] = work
    if let d = try? JSONSerialization.data(withJSONObject: Out.sanitize(final), options: [.prettyPrinted, .sortedKeys]) {
        try? d.write(to: out.deletingPathExtension().appendingPathExtension("manifest.json"))
    }
    return final
}
