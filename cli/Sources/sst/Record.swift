import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Screen recorder: SCStream -> AVAssetWriter (.mov, H.264 + optional system-audio AAC).
/// Optional mic runs in parallel via AVAudioRecorder and is muxed in at stop.
final class ScreenRecorderCLI: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var vIn: AVAssetWriterInput?
    private var aIn: AVAssetWriterInput?
    private var started = false
    private var firstPTS = CMTime.invalid
    private(set) var frames = 0
    private(set) var droppedIncomplete = 0
    private(set) var streamError: Error?
    private let q = DispatchQueue(label: "sst.rec")
    let videoURL: URL
    let systemAudio: Bool

    init(videoURL: URL, systemAudio: Bool) {
        self.videoURL = videoURL; self.systemAudio = systemAudio
    }

    func start(target: CaptureTarget, fps: Int, cursor: Bool) async throws {
        var w = Int(target.pixelSize.width), h = Int(target.pixelSize.height)
        let maxEdge = 3840
        if max(w, h) > maxEdge { let s = Double(maxEdge) / Double(max(w, h)); w = Int(Double(w) * s); h = Int(Double(h) * s) }
        w &= ~1; h &= ~1
        try ensureParent(videoURL)
        try? FileManager.default.removeItem(at: videoURL)
        let wr = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: max(4_000_000, w * h * 4), AVVideoExpectedSourceFrameRateKey: fps],
        ])
        v.expectsMediaDataInRealTime = true
        wr.add(v); vIn = v
        if systemAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000])
            a.expectsMediaDataInRealTime = true
            wr.add(a); aIn = a
        }
        guard wr.startWriting() else { throw SSTError.failure("writer: \(wr.error?.localizedDescription ?? "?")") }
        writer = wr

        let cfg = SCStreamConfiguration()
        if let r = target.sourceRect { cfg.sourceRect = r }
        cfg.width = w; cfg.height = h
        cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        cfg.queueDepth = 8
        cfg.showsCursor = cursor
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        cfg.capturesAudio = systemAudio
        if systemAudio { cfg.sampleRate = 48_000; cfg.channelCount = 2 }
        let s = SCStream(filter: target.filter, configuration: cfg, delegate: self)
        try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: q)
        if systemAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: q) }
        try await withCaptureLock(timeout: 60) { try await withTimeout(20, "SCStream.startCapture") { try await s.startCapture() } }
        stream = s
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sb.isValid, let wr = writer, wr.status == .writing else { return }
        switch type {
        case .screen:
            guard let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = atts.first?[.status] as? Int, let st = SCFrameStatus(rawValue: raw), st == .complete else {
                droppedIncomplete += 1; return
            }
            let pts = sb.presentationTimeStamp
            if !started { wr.startSession(atSourceTime: pts); firstPTS = pts; started = true }
            if vIn?.isReadyForMoreMediaData == true { vIn?.append(sb); frames += 1 }
        case .audio:
            guard started, let a = aIn, a.isReadyForMoreMediaData else { return }
            if sb.presentationTimeStamp >= firstPTS { a.append(sb) }
        default: break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { streamError = error }

    /// Stops capture, extends the last frame to "now", finalizes. Returns seconds recorded.
    func stop() async throws -> Double {
        if let s = stream { try? await withTimeout(15, "SCStream.stopCapture") { try await s.stopCapture() } }
        stream = nil
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Double, Error>) in
            q.async {
                guard let wr = self.writer else { return cont.resume(throwing: SSTError.failure("not recording")) }
                guard self.started else {
                    wr.cancelWriting()
                    return cont.resume(throwing: SSTError.failure("no frames captured (screen permission revoked or display asleep?)"))
                }
                wr.endSession(atSourceTime: now)
                self.vIn?.markAsFinished(); self.aIn?.markAsFinished()
                wr.finishWriting {
                    if wr.status == .completed { cont.resume(returning: CMTimeGetSeconds(CMTimeSubtract(now, self.firstPTS))) }
                    else { cont.resume(throwing: SSTError.failure("finalize: \(wr.error?.localizedDescription ?? "unknown")")) }
                }
            }
        }
    }
}

/// Microphone/voice recorder (AAC m4a).
final class VoiceRecorder {
    let url: URL
    private var rec: AVAudioRecorder?
    init(url: URL) { self.url = url }
    func start(deviceHint: String?) throws {
        try Permissions.requireMic()
        try ensureParent(url)
        let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                                          AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
        guard r.record() else { throw SSTError.failure("microphone recorder failed to start") }
        rec = r
    }
    func stop() -> Double { let t = rec?.currentTime ?? 0; rec?.stop(); return t }
}

// MARK: - Stop signalling (SIGINT/SIGTERM or a stop file) so agents can run `record start` / `record stop`.

final class StopSignal: @unchecked Sendable {
    private var sources: [DispatchSourceSignal] = []
    private(set) var fired = false
    func trigger() { fired = true }
    init(installSignals: Bool = true) {
        guard installSignals else { return }
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            s.setEventHandler { [weak self] in self?.fired = true }
            s.resume(); sources.append(s)
        }
    }
    /// Wait until duration elapses, a signal arrives, or stopFile appears.
    func wait(duration: Double?, stopFile: URL?) async {
        let start = Date()
        while !fired {
            if let d = duration, Date().timeIntervalSince(start) >= d { return }
            if let f = stopFile, FileManager.default.fileExists(atPath: f.path) { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

enum Sessions {
    static var dir: URL { UsageLog.dir.appendingPathComponent("sessions") }
    static func file(_ id: String) -> URL { dir.appendingPathComponent("\(id).json") }
    static func write(_ id: String, _ obj: JSON) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: Out.sanitize(obj), options: [.sortedKeys]) { try? d.write(to: file(id), options: .atomic) }
    }
    static func read(_ id: String) -> JSON? {
        guard let d = try? Data(contentsOf: file(id)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? JSON
    }
}

/// Core in-process recording used by `record` and by the tutorial pipeline.
struct RecordingResult { let output: URL; let seconds: Double; let frames: Int; let mic: Bool; let systemAudio: Bool }

func recordScreen(args: Args, output: URL, duration: Double?, stop: StopSignal?, stopFile: URL?,
                  during: (() async throws -> Void)? = nil) async throws -> RecordingResult {
    // Serialise SCK start-up across sst processes (see Capture.swift field finding); released once frames flow.
    try await acquireProcessCaptureLock(timeout: 120)
    let c = try await shareable()
    let target = try resolveTarget(c, args)
    let useMic = args.has("mic")
    if useMic { try Permissions.requireMic() }
    let wantsMic = useMic
    let rawVideo = output.deletingPathExtension().appendingPathExtension("screen.mov")
    let rawMic = output.deletingPathExtension().appendingPathExtension("mic.m4a")
    let rec = ScreenRecorderCLI(videoURL: wantsMic || output.pathExtension.lowercased() != "mov" ? rawVideo : output,
                                systemAudio: args.has("system-audio"))
    let voice = wantsMic ? VoiceRecorder(url: rawMic) : nil
    try await rec.start(target: target, fps: try args.int("fps") ?? 30, cursor: !args.has("no-cursor"))
    try voice?.start(deviceHint: args.opt("mic-device"))
    await releaseProcessCaptureLock(settle: 0.75)
    var duringError: Error? = nil
    if let during { do { try await during() } catch { duringError = error } }
    if let stop { await stop.wait(duration: duration, stopFile: stopFile) }
    else if let d = duration { try? await Task.sleep(nanoseconds: UInt64(d * 1e9)) }
    _ = voice?.stop()
    // Hold the lock through stop + exit so our SCK teardown can't stall another agent's start-up.
    try? await acquireProcessCaptureLock(timeout: 120)
    let secs = try await rec.stop()
    if let e = duringError { throw e }
    if rec.videoURL != output {
        // Mux screen (+system audio) + mic into the requested container (mp4/mov) at source resolution.
        var audio: [URL] = []
        if wantsMic { audio.append(rawMic) }
        try await composeAndExport(clips: [ClipSpec(video: rec.videoURL, audio: audio, includeVideoAudio: true, duration: nil)],
                                   output: output, renderSize: nil)
        if !args.has("keep-parts") { try? FileManager.default.removeItem(at: rec.videoURL); if wantsMic { try? FileManager.default.removeItem(at: rawMic) } }
    }
    return RecordingResult(output: output, seconds: secs, frames: rec.frames, mic: wantsMic, systemAudio: args.has("system-audio"))
}

/// `sst record [--duration S] [--mic] [--system-audio] [--region x,y,w,h|--window ID|--app B] -o out.mp4`
/// `sst record start ...` (detached; prints session id) / `sst record stop --session ID` / `sst record status`
func cmdRecord(_ args: Args, rawArgs: [String]) async throws -> JSON {
    let sub = args.positionals.first
    switch sub {
    case "start":
        let id = args.opt("session") ?? "rec-" + UUID().uuidString.prefix(8).lowercased()
        let out = args.output(default: defaultMediaDir().appendingPathComponent("recording-\(timestamp()).mp4").path)
        try Permissions.requireScreen()
        if args.has("mic") { try Permissions.requireMic() }
        var child = rawArgs.filter { $0 != "start" }
        child.removeAll { $0 == "--json" }
        if let i = child.firstIndex(of: "-o") { child.remove(at: i); child.remove(at: i) }
        child = child.filter { !$0.hasPrefix("--output=") && !$0.hasPrefix("--session=") }
        if let i = child.firstIndex(of: "--session") { child.remove(at: i); child.remove(at: i) }
        if let i = child.firstIndex(of: "--output") { child.remove(at: i); child.remove(at: i) }
        child = ["record"] + child + ["--session-run", id, "-o", out.path, "--json"]
        let log = Sessions.dir.appendingPathComponent("\(id).log")
        try FileManager.default.createDirectory(at: Sessions.dir, withIntermediateDirectories: true)
        let pid = try spawnDetached(executable: selfExecutable(), args: child, log: log)
        // Wait until the child reports "recording" (or fails) so the caller knows capture really began.
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let s = Sessions.read(id), let st = s["state"] as? String, st != "starting" {
                if st == "failed" { throw SSTError.failure("recorder failed to start: \(s["error"] ?? "?")") }
                return ["ok": true, "session": id, "pid": Int(pid), "state": st, "output": out, "log": log]
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return ["ok": true, "session": id, "pid": Int(pid), "state": "starting", "output": out, "log": log,
                "warning": "child did not confirm within 15s; check `sst record status --session \(id)`"]
    case "stop":
        guard let id = args.opt("session") ?? latestRunningSession() else { throw SSTError.usage("record stop --session ID (no running session found)") }
        guard let s = Sessions.read(id), let pid = s["pid"] as? Int else { throw SSTError.usage("unknown session \(id)") }
        kill(pid_t(pid), SIGINT)
        let deadline = Date().addingTimeInterval(try args.double("timeout") ?? 60)
        while Date() < deadline {
            if let s2 = Sessions.read(id), let st = s2["state"] as? String, st == "finished" || st == "failed" {
                if st == "failed" { throw SSTError.failure("recording failed: \(s2["error"] ?? "?")") }
                var r = s2; r["ok"] = true; return r
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw SSTError(code: .timeout, kind: "timeout", message: "session \(id) did not finalize in time")
    case "status":
        if let id = args.opt("session") { return ["ok": true, "session": Sessions.read(id) ?? ["state": "unknown"]] }
        let all = (try? FileManager.default.contentsOfDirectory(at: Sessions.dir, includingPropertiesForKeys: nil)) ?? []
        let ss = all.filter { $0.pathExtension == "json" }.compactMap { Sessions.read($0.deletingPathExtension().lastPathComponent) }
        return ["ok": true, "sessions": ss.filter { ($0["state"] as? String) == "recording" }]
    default:
        let out = args.output(default: defaultMediaDir().appendingPathComponent("recording-\(timestamp()).mp4").path)
        let duration = try args.double("duration")
        let sessionId = args.opt("session-run")
        if duration == nil && sessionId == nil && isatty(0) == 0 {
            Out.log("no --duration given; recording until SIGINT/SIGTERM")
        }
        if let id = sessionId { Sessions.write(id, ["session": id, "pid": Int(getpid()), "state": "starting", "output": out]) }
        let stop = StopSignal(installSignals: !daemonMode)
        do {
            let maxDur = try args.double("max-duration")
            let maxD = duration ?? maxDur ?? 3600
            let r = try await recordScreen(args: args, output: out, duration: maxD, stop: stop, stopFile: nil, during: {
                if let id = sessionId { Sessions.write(id, ["session": id, "pid": Int(getpid()), "state": "recording", "output": out, "started_at": Date()]) }
            })
            let res: JSON = ["ok": true, "output": r.output, "seconds": r.seconds, "frames": r.frames, "mic": r.mic, "system_audio": r.systemAudio,
                             "media_seconds": r.seconds]
            if let id = sessionId { var s = res; s["session"] = id; s["state"] = "finished"; s["pid"] = Int(getpid()); Sessions.write(id, s) }
            return res
        } catch {
            if let id = sessionId { Sessions.write(id, ["session": id, "state": "failed", "error": "\(error)"]) }
            throw error
        }
    }
}

func latestRunningSession() -> String? {
    let all = (try? FileManager.default.contentsOfDirectory(at: Sessions.dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    return all.filter { $0.pathExtension == "json" }
        .compactMap { u -> (String, Date)? in
            let id = u.deletingPathExtension().lastPathComponent
            guard (Sessions.read(id)?["state"] as? String) == "recording" else { return nil }
            let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return (id, d)
        }.sorted { $0.1 > $1.1 }.first?.0
}

/// `sst voice [--duration S] -o out.m4a` (foreground; SIGINT stops).
func cmdVoice(_ args: Args) async throws -> JSON {
    let out = args.output(default: defaultMediaDir().appendingPathComponent("voice-\(timestamp()).m4a").path)
    let v = VoiceRecorder(url: out)
    try v.start(deviceHint: nil)
    let stop = StopSignal()
    await stop.wait(duration: try args.double("duration") ?? 3600, stopFile: nil)
    let secs = v.stop()
    return ["ok": true, "output": out, "seconds": secs, "media_seconds": secs]
}

func selfExecutable() -> String {
    var buf = [CChar](repeating: 0, count: 4096); var size = UInt32(buf.count)
    _NSGetExecutablePath(&buf, &size)
    return URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath().path
}

/// posix_spawn in a new session so the recorder survives the agent's shell exiting.
func spawnDetached(executable: String, args: [String], log: URL) throws -> pid_t {
    var attr: posix_spawnattr_t? = nil
    posix_spawnattr_init(&attr); defer { posix_spawnattr_destroy(&attr) }
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    var fa: posix_spawn_file_actions_t? = nil
    posix_spawn_file_actions_init(&fa); defer { posix_spawn_file_actions_destroy(&fa) }
    posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&fa, 1, log.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
    posix_spawn_file_actions_addopen(&fa, 2, log.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
    let argv: [UnsafeMutablePointer<CChar>?] = ([executable] + args).map { strdup($0) } + [nil]
    defer { argv.forEach { free($0) } }
    var pid: pid_t = 0
    let rc = posix_spawn(&pid, executable, &fa, &attr, argv, environ)
    guard rc == 0 else { throw SSTError.failure("spawn failed: \(String(cString: strerror(rc)))") }
    return pid
}
