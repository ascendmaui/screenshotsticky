import AVFoundation
import CoreMedia
import ScreenCaptureKit
import ScreenshotStickyCore

// MARK: - Per-source recording plan resolution (pure & testable, matches Mac app track naming)

public struct ResolvedAudioTrack: Equatable, Sendable {
    public let id: RecordingSourceID
    public let title: String
    public let deviceUID: String?

    public init(id: RecordingSourceID, title: String, deviceUID: String? = nil) {
        self.id = id
        self.title = title
        self.deviceUID = deviceUID
    }
}

public struct ResolvedRecordPlan: Equatable, Sendable {
    public let screen: Bool
    public let audioTracks: [ResolvedAudioTrack]

    public init(screen: Bool, audioTracks: [ResolvedAudioTrack]) {
        self.screen = screen
        self.audioTracks = audioTracks
    }

    public var wantsSystemAudio: Bool { audioTracks.contains { $0.id == .systemAudio } }
    public var wantsMic: Bool { audioTracks.contains { $0.id == .microphone } }
    public var isAudioOnly: Bool { !screen && !audioTracks.isEmpty }
    public var needsSCStream: Bool { screen || wantsSystemAudio }
    public var needsMicPermission: Bool { audioTracks.contains { $0.id != .systemAudio } }
}

public enum RecordingPlanResolver {
    public static func matchAudioDevice(
        query: String,
        in devices: [(uid: String, name: String)]
    ) throws -> (uid: String, name: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SSTError.usage("audio device name/UID cannot be empty")
        }
        if let exactUID = devices.first(where: { $0.uid == trimmed }) {
            return exactUID
        }
        if let exactName = devices.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exactName
        }
        let lower = trimmed.lowercased()
        if let partialName = devices.first(where: { $0.name.lowercased().contains(lower) }) {
            return partialName
        }
        if let partialUID = devices.first(where: { $0.uid.lowercased().contains(lower) }) {
            return partialUID
        }
        let availableNames = devices.map(\.name).joined(separator: ", ")
        let suffix = availableNames.isEmpty ? "none connected" : "available: \(availableNames)"
        throw SSTError.noDevice("audio input '\(trimmed)' not found (\(suffix)); run `sst list sources --json`")
    }

    public static func resolve(
        args: Args,
        defaultInput: (uid: String, name: String)?,
        availableDevices: [(uid: String, name: String)]
    ) throws -> ResolvedRecordPlan {
        let screenEnabled = !args.has("no-screen")
        let systemAudioEnabled = args.has("system-audio") && !args.has("no-system-audio")
        let micEnabled = (args.has("mic") || args.opt("mic-device") != nil) && !args.has("no-mic")
        let micQuery = args.opt("mic") ?? args.opt("mic-device")
        let extraInputQueries = args.opts("input")

        var tracks: [ResolvedAudioTrack] = []
        var usedDeviceUIDs = Set<String>()

        if systemAudioEnabled {
            let desc = AudioSourceDescriptor(
                id: .systemAudio,
                displayName: "System Audio",
                kind: .systemAudio
            )
            tracks.append(ResolvedAudioTrack(id: .systemAudio, title: desc.trackTitle, deviceUID: nil))
        }

        if micEnabled {
            let dev: (uid: String, name: String)
            if let q = micQuery, !q.isEmpty {
                dev = try matchAudioDevice(query: q, in: availableDevices)
            } else if let def = defaultInput {
                dev = def
            } else if let first = availableDevices.first {
                dev = first
            } else {
                throw SSTError.noDevice("no microphone / audio input device found; run `sst list sources --json`")
            }
            let desc = AudioSourceDescriptor(
                id: .microphone,
                displayName: dev.name,
                kind: .microphone,
                isDefaultInput: true,
                deviceUID: dev.uid
            )
            tracks.append(ResolvedAudioTrack(id: .microphone, title: desc.trackTitle, deviceUID: dev.uid))
            usedDeviceUIDs.insert(dev.uid)
        }

        for q in extraInputQueries {
            let dev = try matchAudioDevice(query: q, in: availableDevices)
            guard usedDeviceUIDs.insert(dev.uid).inserted else { continue }
            let desc = AudioSourceDescriptor(
                id: .device(dev.uid),
                displayName: dev.name,
                kind: .device,
                isDefaultInput: false,
                deviceUID: dev.uid
            )
            tracks.append(ResolvedAudioTrack(id: .device(dev.uid), title: desc.trackTitle, deviceUID: dev.uid))
        }

        guard screenEnabled || !tracks.isEmpty else {
            throw SSTError.usage(
                "nothing selected: --no-screen requires at least one audio source (--system-audio, --mic, or --input)"
            )
        }

        return ResolvedRecordPlan(screen: screenEnabled, audioTracks: tracks)
    }

    public static func makeAudioTrackConfigs(for tracks: [ResolvedAudioTrack]) -> [AudioTrackConfig] {
        tracks.map { track in
            switch track.id {
            case .systemAudio:
                return AudioTrackConfig(id: track.id, title: track.title, sampleRate: 48_000, channels: 2, bitrate: 160_000)
            case .microphone, .device:
                return AudioTrackConfig(id: track.id, title: track.title, sampleRate: 48_000, channels: 1, bitrate: 128_000)
            case .screen:
                return AudioTrackConfig(id: track.id, title: track.title, sampleRate: 48_000, channels: 2, bitrate: 160_000)
            }
        }
    }

    public static func defaultOutputURL(isAudioOnly: Bool, directory: URL = defaultMoviesDir(), ts: String = timestamp()) -> URL {
        if isAudioOnly {
            return directory.appendingPathComponent("recording-audio-\(ts).m4a")
        }
        return directory.appendingPathComponent("recording-\(ts).mp4")
    }

    public static func fileType(for url: URL, isAudioOnly: Bool) -> AVFileType {
        switch url.pathExtension.lowercased() {
        case "m4a": return .m4a
        case "mov": return .mov
        case "mp4": return .mp4
        default: return isAudioOnly ? .m4a : .mp4
        }
    }

    public static func stripRecordStartArgs(_ rawArgs: [String]) -> [String] {
        var out: [String] = []
        var i = 0
        var removedStart = false
        while i < rawArgs.count {
            let a = rawArgs[i]
            if !removedStart && a == "start" {
                removedStart = true
                i += 1
                continue
            }
            if a == "--json" {
                i += 1
                continue
            }
            if a == "-o" || a == "--output" || a == "--session" {
                i += (i + 1 < rawArgs.count) ? 2 : 1
                continue
            }
            if a.hasPrefix("-o=") || a.hasPrefix("--output=") || a.hasPrefix("--session=") {
                i += 1
                continue
            }
            out.append(a)
            i += 1
        }
        return out
    }
}

// MARK: - AVCaptureSession audio pipeline (mirrors Mac app ScreenRecorder.swift)

private final class CLIAudioCapturePipeline: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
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
            throw SSTError.failure("cannot add audio input \(device.localizedName)")
        }
        session.addInput(input)

        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw SSTError.failure("cannot add audio output for \(device.localizedName)")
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

private func findAVCaptureDevice(uid: String) -> AVCaptureDevice? {
    if let direct = AVCaptureDevice(uniqueID: uid) {
        return direct
    }
    let discovery = AVCaptureDevice.DiscoverySession(
        deviceTypes: [.microphone, .external],
        mediaType: .audio,
        position: .unspecified
    )
    return discovery.devices.first { $0.uniqueID == uid }
}

// MARK: - Multi-track recorder powered by ScreenshotStickyCore.MultiTrackRecordingWriter

final class MultiTrackRecorderCLI: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private var audioPipelines: [CLIAudioCapturePipeline] = []
    private var writer: MultiTrackRecordingWriter?
    private var discardScreenFrames = false
    private(set) var streamError: Error?
    private var startedAt: Date?
    private let sampleQueue = DispatchQueue(label: "sst.rec.samples", qos: .userInitiated)

    let outputURL: URL
    let plan: ResolvedRecordPlan

    init(outputURL: URL, plan: ResolvedRecordPlan) {
        self.outputURL = outputURL
        self.plan = plan
    }

    func start(target: CaptureTarget?, fps: Int, cursor: Bool) async throws {
        try ensureParent(outputURL)
        try? FileManager.default.removeItem(at: outputURL)

        let fileType = RecordingPlanResolver.fileType(for: outputURL, isAudioOnly: plan.isAudioOnly)
        let audioConfigs = RecordingPlanResolver.makeAudioTrackConfigs(for: plan.audioTracks)

        var videoConfig: VideoTrackConfig? = nil
        var streamWidth = 2
        var streamHeight = 2
        if plan.screen, let target {
            var w = Int(target.pixelSize.width)
            var h = Int(target.pixelSize.height)
            let maxEdge = 3840
            if max(w, h) > maxEdge {
                let s = Double(maxEdge) / Double(max(w, h))
                w = Int(Double(w) * s)
                h = Int(Double(h) * s)
            }
            w = max(2, w & ~1)
            h = max(2, h & ~1)
            streamWidth = w
            streamHeight = h
            videoConfig = VideoTrackConfig(width: w, height: h, frameRate: fps)
        }

        let wr = try MultiTrackRecordingWriter(
            url: outputURL,
            fileType: fileType,
            video: videoConfig,
            audioTracks: audioConfigs,
            logger: { Out.log($0) }
        )
        writer = wr
        discardScreenFrames = !plan.screen

        // Build AVCaptureSession pipelines for microphone and extra audio input tracks.
        var startedPipelines: [CLIAudioCapturePipeline] = []
        for track in plan.audioTracks where track.id != .systemAudio {
            guard let uid = track.deviceUID, let device = findAVCaptureDevice(uid: uid) else {
                wr.cancel()
                startedPipelines.forEach { $0.stop() }
                throw SSTError.noDevice("audio input device for '\(track.title)' is unavailable")
            }
            do {
                let pipe = try CLIAudioCapturePipeline(trackID: track.id, device: device, queue: sampleQueue, writer: wr)
                startedPipelines.append(pipe)
            } catch {
                wr.cancel()
                startedPipelines.forEach { $0.stop() }
                throw error
            }
        }

        if plan.needsSCStream {
            guard let target else {
                wr.cancel()
                throw SSTError.failure("internal error: missing CaptureTarget for SCStream")
            }
            let cfg = SCStreamConfiguration()
            if plan.screen, let r = target.sourceRect { cfg.sourceRect = r }
            cfg.width = streamWidth
            cfg.height = streamHeight
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(plan.screen ? fps : 2))
            cfg.queueDepth = plan.screen ? 8 : 2
            cfg.showsCursor = plan.screen && cursor
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.capturesAudio = plan.wantsSystemAudio
            if plan.wantsSystemAudio {
                cfg.sampleRate = 48_000
                cfg.channelCount = 2
            }
            let s = SCStream(filter: target.filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
            if plan.wantsSystemAudio {
                try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
            }
            for p in startedPipelines { p.start() }
            do {
                try await withCaptureLock(timeout: 60) {
                    try await withTimeout(20, "SCStream.startCapture") { try await s.startCapture() }
                }
            } catch {
                startedPipelines.forEach { $0.stop() }
                wr.cancel()
                throw error
            }
            stream = s
        } else {
            for p in startedPipelines { p.start() }
        }

        audioPipelines = startedPipelines
        startedAt = Date()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let wr = writer else { return }
        switch type {
        case .screen:
            if discardScreenFrames { return }
            guard CMSampleBufferDataIsReady(sb), CMSampleBufferIsValid(sb) else { return }
            if let atts = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
               let raw = atts.first?[.status] as? Int,
               let st = SCFrameStatus(rawValue: raw),
               st != .complete {
                return
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sb)
            guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
            wr.appendVideo(pb, hostTime: pts)
        case .audio:
            wr.appendAudio(trackID: .systemAudio, sampleBuffer: sb)
        default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        streamError = error
    }

    func stop() async throws -> (seconds: Double, summary: RecordingSummary) {
        // Give final samples a short moment to arrive.
        try? await Task.sleep(nanoseconds: 150_000_000)

        if let s = stream {
            try? await withTimeout(15, "SCStream.stopCapture") { try await s.stopCapture() }
        }
        stream = nil

        for p in audioPipelines { p.stop() }
        audioPipelines.removeAll()

        // Drain already-queued callbacks on sampleQueue before finalizing.
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sampleQueue.async { cont.resume() }
        }

        guard let wr = writer else { throw SSTError.failure("not recording") }
        let summary = await wr.finish()
        writer = nil

        if let err = summary.writerError {
            throw SSTError.failure("finalize: \(err)")
        }
        if plan.screen && summary.videoFrames == 0 {
            throw SSTError.failure("no frames captured (screen permission revoked or display asleep?)")
        }
        if plan.isAudioOnly && summary.totalAudioSamples == 0 {
            throw SSTError.failure("no audio samples captured (check audio source or permissions)")
        }

        let wallSeconds = startedAt.map { Date().timeIntervalSince($0) } ?? 0
        let mediaSecs = (try? await mediaDuration(outputURL)) ?? wallSeconds
        let finalSecs = (mediaSecs.isFinite && mediaSecs > 0) ? mediaSecs : wallSeconds
        return (finalSecs, summary)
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
        let r = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000,
        ])
        guard r.record() else { throw SSTError.failure("microphone recorder failed to start") }
        rec = r
    }
    func stop() -> Double { let t = rec?.currentTime ?? 0; rec?.stop(); return t }
}

// MARK: - Stop signalling (SIGINT/SIGTERM or a stop file) so agents can run `record start` / `record stop`.

public final class StopSignal: @unchecked Sendable {
    private var sources: [DispatchSourceSignal] = []
    private(set) var fired = false
    public func trigger() { fired = true }
    public init(installSignals: Bool = true) {
        guard installSignals else { return }
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let s = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            s.setEventHandler { [weak self] in self?.fired = true }
            s.resume()
            sources.append(s)
        }
    }
    /// Wait until duration elapses, a signal arrives, or stopFile appears.
    public func wait(duration: Double?, stopFile: URL?) async {
        let start = Date()
        while !fired {
            if let d = duration, Date().timeIntervalSince(start) >= d { return }
            if let f = stopFile, FileManager.default.fileExists(atPath: f.path) { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}

public enum Sessions {
    public static var dir: URL { UsageLog.dir.appendingPathComponent("sessions") }
    public static func file(_ id: String) -> URL { dir.appendingPathComponent("\(id).json") }
    public static func write(_ id: String, _ obj: JSON) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: Out.sanitize(obj), options: [.sortedKeys]) {
            try? d.write(to: file(id), options: .atomic)
        }
    }
    public static func read(_ id: String) -> JSON? {
        guard let d = try? Data(contentsOf: file(id)) else { return nil }
        return (try? JSONSerialization.jsonObject(with: d)) as? JSON
    }
}

/// Core in-process recording used by `record` and by the tutorial pipeline.
public struct RecordingResult {
    public let output: URL
    public let seconds: Double
    public let screen: Bool
    public let frames: Int
    public let mic: Bool
    public let systemAudio: Bool
    public let tracks: [JSON]
}

public func recordScreen(
    args: Args,
    output: URL,
    duration: Double?,
    stop: StopSignal?,
    stopFile: URL?,
    during: (() async throws -> Void)? = nil
) async throws -> RecordingResult {
    let audio = discoverAudioInputs()
    let plan = try RecordingPlanResolver.resolve(
        args: args,
        defaultInput: audio.defaultInput,
        availableDevices: audio.devices
    )

    if plan.needsMicPermission { try Permissions.requireMic() }

    var target: CaptureTarget? = nil
    if plan.needsSCStream {
        try await acquireProcessCaptureLock(timeout: 120)
        let c = try await shareable()
        target = try resolveTarget(c, args)
    }

    let rec = MultiTrackRecorderCLI(outputURL: output, plan: plan)
    try await rec.start(target: target, fps: try args.int("fps") ?? 30, cursor: !args.has("no-cursor"))
    if plan.needsSCStream {
        await releaseProcessCaptureLock(settle: 0.75)
    }

    var duringError: Error? = nil
    if let during {
        do { try await during() } catch { duringError = error }
    }
    if let stop {
        await stop.wait(duration: duration, stopFile: stopFile)
    } else if let d = duration, d > 0 {
        try? await Task.sleep(nanoseconds: UInt64(d * 1e9))
    }

    if plan.needsSCStream {
        try? await acquireProcessCaptureLock(timeout: 120)
    }
    let (secs, summary) = try await rec.stop()
    if let e = duringError { throw e }

    let trackReport: [JSON] = plan.audioTracks.map { track in
        [
            "id": track.id.rawValue,
            "title": track.title,
            "samples": Int(summary.audioSamplesByTrack[track.id] ?? 0),
        ]
    }
    return RecordingResult(
        output: output,
        seconds: secs,
        screen: plan.screen,
        frames: Int(summary.videoFrames),
        mic: plan.wantsMic,
        systemAudio: plan.wantsSystemAudio,
        tracks: trackReport
    )
}

/// `sst record [--no-screen] [--system-audio|--no-system-audio] [--mic [DEVICE]|--no-mic] [--input DEVICE]...`
/// `sst record start ...` (detached; prints session id) / `sst record stop --session ID` / `sst record status`
public func cmdRecord(_ args: Args, rawArgs: [String]) async throws -> JSON {
    let sub = args.positionals.first
    switch sub {
    case "start":
        let audio = discoverAudioInputs()
        let plan = try RecordingPlanResolver.resolve(
            args: args,
            defaultInput: audio.defaultInput,
            availableDevices: audio.devices
        )
        if plan.needsSCStream { try Permissions.requireScreen() }
        if plan.needsMicPermission { try Permissions.requireMic() }

        let id = args.opt("session") ?? "rec-" + UUID().uuidString.prefix(8).lowercased()
        let out = args.output(default: RecordingPlanResolver.defaultOutputURL(isAudioOnly: plan.isAudioOnly).path)
        let stripped = RecordingPlanResolver.stripRecordStartArgs(rawArgs)
        let child = ["record"] + stripped + ["--session-run", id, "-o", out.path, "--json"]
        let log = Sessions.dir.appendingPathComponent("\(id).log")
        try FileManager.default.createDirectory(at: Sessions.dir, withIntermediateDirectories: true)
        let pid = try spawnDetached(executable: selfExecutable(), args: child, log: log)

        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if let s = Sessions.read(id), let st = s["state"] as? String, st != "starting" {
                if st == "failed" { throw SSTError.failure("recorder failed to start: \(s["error"] ?? "?")") }
                return [
                    "ok": true,
                    "session": id,
                    "pid": Int(pid),
                    "state": st,
                    "output": out,
                    "screen": plan.screen,
                    "tracks": plan.audioTracks.map { ["id": $0.id.rawValue, "title": $0.title] },
                    "log": log,
                ]
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        return [
            "ok": true,
            "session": id,
            "pid": Int(pid),
            "state": "starting",
            "output": out,
            "log": log,
            "warning": "child did not confirm within 15s; check `sst record status --session \(id)`",
        ]

    case "stop":
        guard let id = args.opt("session") ?? latestRunningSession() else {
            throw SSTError.usage("record stop --session ID (no running session found)")
        }
        guard let s = Sessions.read(id), let pid = s["pid"] as? Int else {
            throw SSTError.usage("unknown session \(id)")
        }
        kill(pid_t(pid), SIGINT)
        let deadline = Date().addingTimeInterval(try args.double("timeout") ?? 60)
        while Date() < deadline {
            if let s2 = Sessions.read(id), let st = s2["state"] as? String, st == "finished" || st == "failed" {
                if st == "failed" { throw SSTError.failure("recording failed: \(s2["error"] ?? "?")") }
                var r = s2
                r["ok"] = true
                return r
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        throw SSTError(code: .timeout, kind: "timeout", message: "session \(id) did not finalize in time")

    case "status":
        if let id = args.opt("session") {
            return ["ok": true, "session": Sessions.read(id) ?? ["state": "unknown"]]
        }
        let all = (try? FileManager.default.contentsOfDirectory(at: Sessions.dir, includingPropertiesForKeys: nil)) ?? []
        let ss = all.filter { $0.pathExtension == "json" }.compactMap { Sessions.read($0.deletingPathExtension().lastPathComponent) }
        return ["ok": true, "sessions": ss.filter { ($0["state"] as? String) == "recording" }]

    default:
        let isAudioOnly = args.has("no-screen")
        let out = args.output(default: RecordingPlanResolver.defaultOutputURL(isAudioOnly: isAudioOnly).path)
        let duration = try args.double("duration")
        let sessionId = args.opt("session-run")
        if duration == nil && sessionId == nil && isatty(0) == 0 {
            Out.log("no --duration given; recording until SIGINT/SIGTERM")
        }
        if let id = sessionId {
            Sessions.write(id, ["session": id, "pid": Int(getpid()), "state": "starting", "output": out])
        }
        let stop = StopSignal(installSignals: !daemonMode)
        do {
            let maxDur = try args.double("max-duration")
            let maxD = duration ?? maxDur ?? 3600
            let r = try await recordScreen(args: args, output: out, duration: maxD, stop: stop, stopFile: nil, during: {
                if let id = sessionId {
                    Sessions.write(id, ["session": id, "pid": Int(getpid()), "state": "recording", "output": out, "started_at": Date()])
                }
            })
            let res: JSON = [
                "ok": true,
                "output": r.output,
                "seconds": r.seconds,
                "media_seconds": r.seconds,
                "screen": r.screen,
                "frames": r.frames,
                "mic": r.mic,
                "system_audio": r.systemAudio,
                "tracks": r.tracks,
            ]
            if let id = sessionId {
                var s = res
                s["session"] = id
                s["state"] = "finished"
                s["pid"] = Int(getpid())
                Sessions.write(id, s)
            }
            return res
        } catch {
            if let id = sessionId {
                Sessions.write(id, ["session": id, "state": "failed", "error": "\(error)"])
            }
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
public func cmdVoice(_ args: Args) async throws -> JSON {
    let out = args.output(default: defaultMoviesDir().appendingPathComponent("voice-\(timestamp()).m4a").path)
    let v = VoiceRecorder(url: out)
    try v.start(deviceHint: nil)
    let stop = StopSignal()
    await stop.wait(duration: try args.double("duration") ?? 3600, stopFile: nil)
    let secs = v.stop()
    return ["ok": true, "output": out, "seconds": secs, "media_seconds": secs]
}

public func selfExecutable() -> String {
    var buf = [CChar](repeating: 0, count: 4096)
    var size = UInt32(buf.count)
    _NSGetExecutablePath(&buf, &size)
    return URL(fileURLWithPath: String(cString: buf)).resolvingSymlinksInPath().path
}

/// posix_spawn in a new session so the recorder survives the agent's shell exiting.
public func spawnDetached(executable: String, args: [String], log: URL) throws -> pid_t {
    var attr: posix_spawnattr_t? = nil
    posix_spawnattr_init(&attr)
    defer { posix_spawnattr_destroy(&attr) }
    posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSID))
    var fa: posix_spawn_file_actions_t? = nil
    posix_spawn_file_actions_init(&fa)
    defer { posix_spawn_file_actions_destroy(&fa) }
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
