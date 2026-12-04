import AppKit
import Foundation

public func cmdDaemon(_ args: Args) async throws -> JSON {
    switch args.positionals.first {
    case "start":
        if Daemon.forwardPing() { return ["ok": true, "state": "already_running", "socket": Daemon.socketPath] }
        try FileManager.default.createDirectory(at: UsageLog.dir, withIntermediateDirectories: true)
        let log = UsageLog.dir.appendingPathComponent("sstd.log")
        let pid = try spawnDetached(executable: selfExecutable(), args: ["serve"], log: log)
        for _ in 0..<100 {
            if Daemon.forwardPing() {
                return ["ok": true, "state": "running", "pid": Int(pid), "socket": Daemon.socketPath, "log": log]
            }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw SSTError.failure("broker did not come up; see \(log.path)")
    case "stop":
        guard let r = Daemon.forward(argv: ["__shutdown"], agent: "system", runId: "") else {
            return ["ok": true, "state": "not_running"]
        }
        return r
    case "status", nil:
        guard let r = Daemon.forward(argv: ["__ping"], agent: "system", runId: "") else {
            return ["ok": true, "state": "not_running", "socket": Daemon.socketPath]
        }
        var x = r
        x["state"] = "running"
        return x
    default:
        throw SSTError.usage("daemon start|stop|status")
    }
}

@MainActor
public func dispatch(_ cmd: String, _ args: Args, _ raw: [String]) async throws -> JSON {
    switch cmd {
    case "doctor": return try await cmdDoctor(args)
    case "list": return try await cmdList(args)
    case "capture", "screenshot": return try await cmdCapture(args)
    case "record": return try await cmdRecord(args, rawArgs: raw)
    case "voice": return try await cmdVoice(args)
    case "say", "tts": return try cmdSay(args)
    case "title": return try await cmdTitle(args)
    case "stitch": return try await cmdStitch(args)
    case "export": return try await cmdExport(args)
    case "probe": return try await cmdProbe(args)
    case "tutorial": return try await cmdTutorial(args)
    case "usage": return try cmdUsage(args)
    case "version", "--version": return ["ok": true, "version": sstVersion]
    default: throw SSTError.usage("unknown command '\(cmd)'")
    }
}

public enum SSTCLI {
    @MainActor
    public static func run(argv: [String]) async -> Never {
        _ = CGMainDisplayID() // initialise CoreGraphics/WindowServer connection for ScreenCaptureKit

        if argv.isEmpty || ["-h", "--help"].contains(argv[0]) {
            print(HelpText.main)
            exit(0)
        }
        if argv[0] == "help" {
            if argv.count >= 2, let sub = HelpText.forCommand(argv[1]) {
                print(sub)
            } else {
                print(HelpText.main)
            }
            exit(0)
        }

        let command = argv[0]
        let rest = Array(argv.dropFirst())

        // Handle `<cmd> --help` / `<cmd> -h` before strict option parsing so e.g. `sst record --help` always succeeds.
        if rest.contains("--help") || rest.contains("-h") {
            print(HelpText.forCommand(command) ?? HelpText.main)
            exit(0)
        }

        if command == "serve" {
            Daemon.serve()
        }

        // Pre-scan --json / --quiet so even usage-error output respects them.
        Out.json = rest.contains("--json")
        Out.quiet = rest.contains("--quiet") || rest.contains("-q")

        let started = Date()
        var exitCode: ExitCode = .ok
        var result: JSON = [:]
        var ctx: AgentContext? = nil

        do {
            let args = try Args(rest)
            Out.json = args.has("json")
            Out.quiet = args.has("quiet")
            if args.has("help") {
                print(HelpText.forCommand(command) ?? HelpText.main)
                exit(0)
            }
            ctx = try resolveAgent(args)
            if command == "sync" {
                result = try cmdSync(args, ctx: ctx!)
            } else if command == "daemon" {
                result = try await cmdDaemon(args)
            } else if Daemon.forwarded.contains(command),
                      let fwd = Daemon.forward(argv: argv, agent: ctx!.agent, runId: ctx!.runId) {
                result = fwd
                if let e = fwd["error"] as? JSON, let code = e["exit_code"] as? Int {
                    exitCode = ExitCode(rawValue: Int32(code)) ?? .failure
                }
            } else {
                result = try await dispatch(command, args, rest)
            }
        } catch let e as SSTError {
            exitCode = e.code
            result = [
                "ok": false,
                "error": [
                    "kind": e.kind,
                    "message": e.message,
                    "hint": (e.hint.map { $0 as Any }) ?? NSNull(),
                    "exit_code": Int(e.code.rawValue),
                ],
            ]
        } catch {
            exitCode = .failure
            result = [
                "ok": false,
                "error": [
                    "kind": "failure",
                    "message": "\(error)",
                    "exit_code": 1,
                ],
            ]
        }

        result["command"] = command
        if let c = ctx {
            result["agent"] = c.agent
            result["run_id"] = c.runId
        }
        Out.emit(result)

        // Ledger: every invocation, success or not (WS2 store ingests this).
        if command != "usage" && command != "sync" {
            let err = (result["error"] as? JSON)
            var rec: JSON = [
                "ts": Date(),
                "v": sstVersion,
                "command": command + ((command == "record" && ["start", "stop", "status"].contains(rest.first ?? "")) ? " " + rest[0] : ""),
                "args": UsageLog.redact(rest),
                "exit_code": Int(exitCode.rawValue),
                "duration_ms": Int(Date().timeIntervalSince(started) * 1000),
                "media_seconds": result["media_seconds"] as? Double ?? 0,
                "host": Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
                "pid": Int(getpid()),
                // No context means the key check (or arg parsing) failed: never attribute that run to the claimed agent.
                "agent": ctx?.agent ?? "unauthenticated",
                "run_id": ctx?.runId ?? "",
                "auth_mode": ctx?.authMode ?? "failed",
                "key_fp": (ctx?.keyFingerprint.map { $0 as Any }) ?? NSNull(),
            ]
            if ctx == nil {
                rec["claimed_agent"] = (
                    CommandLine.arguments.firstIndex(of: "--agent").flatMap { i in
                        i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil
                    } ?? ProcessInfo.processInfo.environment["SST_AGENT"] ?? "unknown"
                ).lowercased()
            }
            if let o = result["output"] { rec["output"] = o }
            if let e = err { rec["error_kind"] = e["kind"]; rec["error"] = e["message"] }
            UsageLog.append(rec)
        }

        // Honor-system, once-ever star interstitial (stderr only; never blocks when suppressed; never alters stdout/exit code).
        StarInterstitial.runIfNeeded(
            exitCode: exitCode.rawValue,
            isJSON: Out.json,
            isQuiet: Out.quiet
        )

        exit(exitCode.rawValue)
    }
}
