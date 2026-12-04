import Foundation

/// `sst serve`: one long-lived broker process per Mac that owns every ScreenCaptureKit session.
///
/// Why: on macOS 26 several short-lived processes under the same responsible host app racing ScreenCaptureKit
/// produce stalls and spurious "user declined TCCs" errors (measured on the MacBook Max: 2-4 of 5 concurrent
/// starts failed). Inside ONE process, many SCStreams and screenshots coexist fine. So when the broker is running,
/// capture/record/list/doctor/tutorial calls from any agent are forwarded to it over a Unix socket;
/// everything else (say/title/stitch/export/probe/usage) runs locally.
///
/// Wire format: one JSON line request {"argv": [...], "agent": "...", "run_id": "..."} -> one JSON line response.
public enum Daemon {
    public static var socketPath: String { UsageLog.dir.appendingPathComponent("sstd.sock").path }
    public static let forwarded: Set<String> = ["capture", "screenshot", "record", "list", "doctor", "tutorial"]

    // MARK: client

    public static func forward(argv: [String], agent: String, runId: String) -> JSON? {
        if ProcessInfo.processInfo.environment["SST_NO_DAEMON"] == "1" { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let path = socketPath
        guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutablePointer(to: &addr.sun_path) { $0.withMemoryRebound(to: CChar.self, capacity: 104) { strcpy($0, path) } }
        let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0 else { return nil }
        let req: JSON = ["argv": absolutize(argv), "agent": agent, "run_id": runId]
        guard var data = try? JSONSerialization.data(withJSONObject: req) else { return nil }
        data.append(0x0a)
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
        guard let line = readLine(fd) else { return ["ok": false, "error": ["kind": "daemon", "message": "broker closed connection", "exit_code": 1]] }
        var r = (try? JSONSerialization.jsonObject(with: line)) as? JSON ?? ["ok": false, "error": ["kind": "daemon", "message": "bad broker reply", "exit_code": 1]]
        r["via"] = "sstd"
        return r
    }

    /// Paths are resolved against the client's cwd before forwarding.
    static func absolutize(_ argv: [String]) -> [String] {
        let cwd = FileManager.default.currentDirectoryPath
        func abs(_ p: String) -> String {
            let e = (p as NSString).expandingTildeInPath
            return e.hasPrefix("/") ? e : URL(fileURLWithPath: e, relativeTo: URL(fileURLWithPath: cwd)).standardizedFileURL.path
        }
        var out = argv
        var i = 0
        while i < out.count {
            if (out[i] == "-o" || out[i] == "--output") && i + 1 < out.count { out[i + 1] = abs(out[i + 1]); i += 1 }
            else if out[i].hasPrefix("--output=") { out[i] = "--output=" + abs(String(out[i].dropFirst(9))) }
            else if out[i].hasPrefix("-o=") { out[i] = "-o=" + abs(String(out[i].dropFirst(3))) }
            i += 1
        }
        if out.first == "tutorial", out.count > 1, !out[1].hasPrefix("-") { out[1] = abs(out[1]) }
        return out
    }

    static func readLine(_ fd: Int32) -> Data? {
        var buf = Data(); var byte: UInt8 = 0
        while read(fd, &byte, 1) == 1 { if byte == 0x0a { return buf }; buf.append(byte) }
        return buf.isEmpty ? nil : buf
    }

    // MARK: server

    @MainActor static var sessions: [String: (stop: StopSignal, task: Task<JSON, Error>, state: JSON)] = [:]

    public static func serve() -> Never {
        daemonMode = true
        signal(SIGPIPE, SIG_IGN)
        try? FileManager.default.createDirectory(at: UsageLog.dir, withIntermediateDirectories: true)
        let path = socketPath
        if forwardPing() { Out.log("broker already running at \(path)"); exit(0) }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { $0.withMemoryRebound(to: CChar.self, capacity: 104) { strcpy($0, path) } }
        let b = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard b == 0, listen(fd, 64) == 0 else { Out.log("bind/listen failed: \(String(cString: strerror(errno)))"); exit(1) }
        chmod(path, 0o600)
        Out.log("sstd \(sstVersion) listening on \(path) pid \(getpid())")
        Thread.detachNewThread {
            while true {
                let c = accept(fd, nil, nil)
                guard c >= 0 else { continue }
                Thread.detachNewThread { handle(c) }
            }
        }
        RunLoop.main.run()
        exit(0)
    }

    public static func forwardPing() -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0); defer { close(fd) }
        var addr = sockaddr_un(); addr.sun_family = sa_family_t(AF_UNIX)
        let path = socketPath
        withUnsafeMutablePointer(to: &addr.sun_path) { $0.withMemoryRebound(to: CChar.self, capacity: 104) { strcpy($0, path) } }
        return withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } } == 0
    }

    static func handle(_ c: Int32) {
        guard let line = readLine(c), let req = (try? JSONSerialization.jsonObject(with: line)) as? JSON,
              let argv = req["argv"] as? [String], let cmd = argv.first else { close(c); return }
        let agent = req["agent"] as? String ?? "unknown"
        let sem = DispatchSemaphore(value: 0)
        var result: JSON = [:]
        Task { @MainActor in
            do {
                let args = try Args(Array(argv.dropFirst()))
                result = try await serverDispatch(cmd, args, agent: agent)
            } catch let e as SSTError {
                result = ["ok": false, "error": ["kind": e.kind, "message": e.message, "hint": (e.hint.map { $0 as Any }) ?? NSNull(), "exit_code": Int(e.code.rawValue)]]
            } catch {
                result = ["ok": false, "error": ["kind": "failure", "message": "\(error)", "exit_code": 1]]
            }
            sem.signal()
        }
        sem.wait()
        if var d = try? JSONSerialization.data(withJSONObject: Out.sanitize(result)) {
            d.append(0x0a); _ = d.withUnsafeBytes { write(c, $0.baseAddress, d.count) }
        }
        close(c)
    }

    @MainActor static func serverDispatch(_ cmd: String, _ args: Args, agent: String) async throws -> JSON {
        if cmd == "record" { return try await serverRecord(args, agent: agent) }
        if cmd == "__ping" { return ["ok": true, "pid": Int(getpid()), "sessions": sessions.count] }
        if cmd == "__shutdown" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { unlink(socketPath); exit(0) }
            return ["ok": true, "stopping": true]
        }
        return try await dispatch(cmd, args, [])
    }

    @MainActor static func serverRecord(_ args: Args, agent: String) async throws -> JSON {
        switch args.positionals.first {
        case "start":
            let id = args.opt("session") ?? "rec-" + UUID().uuidString.prefix(8).lowercased()
            guard sessions[id] == nil else { throw SSTError.usage("session \(id) already exists") }
            let out = args.output(default: RecordingPlanResolver.defaultOutputURL(isAudioOnly: args.has("no-screen")).path)
            let stop = StopSignal(installSignals: false)
            let maxD = try args.double("max-duration") ?? 3600
            let box = StartBox()
            let task = Task<JSON, Error> { @MainActor in
                do {
                    let r = try await recordScreen(args: args, output: out, duration: maxD, stop: stop, stopFile: nil, during: { box.started = true })
                    return ["ok": true, "session": id, "agent": agent, "state": "finished", "output": r.output, "seconds": r.seconds,
                            "screen": r.screen, "frames": r.frames, "mic": r.mic, "system_audio": r.systemAudio,
                            "tracks": r.tracks, "media_seconds": r.seconds]
                } catch { box.error = error; throw error }
            }
            sessions[id] = (stop, task, ["session": id, "agent": agent, "output": out, "started_at": Date(), "state": "recording"])
            let deadline = Date().addingTimeInterval(60)
            while !box.started && box.error == nil && Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
            if let e = box.error { sessions[id] = nil; throw e }
            let started = box.started
            return ["ok": true, "session": id, "state": started ? "recording" : "starting", "output": out, "pid": Int(getpid())]
        case "stop":
            guard let id = args.opt("session") ?? sessions.keys.sorted().last, let s = sessions[id] else { throw SSTError.usage("no such running session") }
            s.stop.trigger()
            defer { sessions[id] = nil }
            return try await s.task.value
        case "status":
            return ["ok": true, "sessions": sessions.values.map { $0.state }]
        default:
            return try await dispatch("record", args, [])
        }
    }

    final class StartBox { var started = false; var error: Error? }
}
