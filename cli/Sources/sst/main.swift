import AppKit
import Foundation

let helpText = """
sst \(sstVersion): ScreenshotSticky CLI for AI agents (screen capture, recording, voice, tutorial videos)

USAGE: sst <command> [options] [--json] [--agent NAME]

  doctor [--request]                       permissions, displays, mics; --request shows macOS prompts
  list displays|windows|mics|voices
  capture [--display N|--window ID|--app BUNDLE] [--region x,y,w,h] [--no-cursor] -o shot.png
  record  [--duration S] [--mic] [--system-audio] [--fps 30] [target opts] -o rec.mp4   (foreground; SIGINT stops)
  record start [same opts] -o rec.mp4      detached; prints {session}
  record stop [--session ID]               finalize; prints output + seconds
  record status [--session ID]
  voice   [--duration S] -o voice.m4a      microphone only
  say     "text" [--voice NAME] [--rate WPM] -o narration.m4a     on-device TTS (macOS say)
  title   --text "..." [--subtitle ...] [--duration 3] [--size 1920x1080] [--image png] -o title.mp4
  stitch  a.mp4 b.mov ... [--audio narration.m4a] [--size 1920x1080] -o out.mp4
  export  in.mov [--size 1920x1080] -o out.mp4                     YouTube-ready H.264/AAC MP4
  probe   file.mp4
  tutorial script.json [-o out.mp4] [--fallback-slides] [--plan]  full pipeline: narrate, record, title, stitch, export, SRT
  usage   [--agent NAME] [--since ISO] [--tail N]                   per-agent ledger summary
  sync    [--dry-run] [--batch 500]        upload this agent's ledger lines to the agent-broker (needs SST_API_KEY)
  serve                                    run the per-Mac capture broker in the foreground (recommended for
                                           concurrent agents; capture/record/list/doctor/tutorial auto-route to it)
  daemon start|stop|status                 manage the broker in the background (SST_NO_DAEMON=1 bypasses it)

AGENT IDENTITY (WS2 hook): --agent or SST_AGENT = claude-code|chatgpt|antigravity|grok-bot|supergrok|human
  SST_API_KEY (verified by the agent-broker, fingerprint only stored), SST_REQUIRE_AUTH=1 to enforce,
  SST_BROKER_URL to override the broker, SST_OFFLINE=1 to skip verification, SST_HOME to relocate ledger.
EXIT CODES: 0 ok, 1 failure, 2 usage, 3 permission (TCC), 4 no device, 6 auth, 7 timeout
"""

func cmdDaemon(_ args: Args) async throws -> JSON {
    switch args.positionals.first {
    case "start":
        if Daemon.forwardPing() { return ["ok": true, "state": "already_running", "socket": Daemon.socketPath] }
        try FileManager.default.createDirectory(at: UsageLog.dir, withIntermediateDirectories: true)
        let log = UsageLog.dir.appendingPathComponent("sstd.log")
        let pid = try spawnDetached(executable: selfExecutable(), args: ["serve"], log: log)
        for _ in 0..<100 { if Daemon.forwardPing() { return ["ok": true, "state": "running", "pid": Int(pid), "socket": Daemon.socketPath, "log": log] }; try await Task.sleep(nanoseconds: 50_000_000) }
        throw SSTError.failure("broker did not come up; see \(log.path)")
    case "stop":
        guard let r = Daemon.forward(argv: ["__shutdown"], agent: "system", runId: "") else { return ["ok": true, "state": "not_running"] }
        return r
    case "status", nil:
        guard let r = Daemon.forward(argv: ["__ping"], agent: "system", runId: "") else { return ["ok": true, "state": "not_running", "socket": Daemon.socketPath] }
        var x = r; x["state"] = "running"; return x
    default: throw SSTError.usage("daemon start|stop|status")
    }
}

@MainActor
func dispatch(_ cmd: String, _ args: Args, _ raw: [String]) async throws -> JSON {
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

let argv = Array(CommandLine.arguments.dropFirst())
_ = CGMainDisplayID() // initialise the CoreGraphics/WindowServer connection for ScreenCaptureKit
if argv.isEmpty || ["help", "-h", "--help"].contains(argv[0]) {
    print(helpText); exit(0)
}
let command = argv[0]
let rest = Array(argv.dropFirst())
if command == "serve" { Daemon.serve() }
let started = Date()
var exitCode: ExitCode = .ok
var result: JSON = [:]
var ctx: AgentContext? = nil
do {
    let args = try Args(rest)
    Out.json = args.has("json")
    if args.has("help") { print(helpText); exit(0) }
    ctx = try resolveAgent(args)
    if command == "sync" {
        result = try cmdSync(args, ctx: ctx!)
    } else if command == "daemon" {
        result = try await cmdDaemon(args)
    } else if Daemon.forwarded.contains(command), let fwd = Daemon.forward(argv: argv, agent: ctx!.agent, runId: ctx!.runId) {
        result = fwd
        if let e = fwd["error"] as? JSON, let code = e["exit_code"] as? Int { exitCode = ExitCode(rawValue: Int32(code)) ?? .failure }
    } else {
        result = try await dispatch(command, args, rest)
    }
} catch let e as SSTError {
    exitCode = e.code
    result = ["ok": false, "error": ["kind": e.kind, "message": e.message, "hint": (e.hint.map { $0 as Any }) ?? NSNull(), "exit_code": Int(e.code.rawValue)]]
} catch {
    exitCode = .failure
    result = ["ok": false, "error": ["kind": "failure", "message": "\(error)", "exit_code": 1]]
}
result["command"] = command
if let c = ctx { result["agent"] = c.agent; result["run_id"] = c.runId }
Out.emit(result)

// Ledger: every invocation, success or not (WS2 store ingests this).
if command != "usage" && command != "sync" {
    let err = (result["error"] as? JSON)
    var rec: JSON = [
        "ts": Date(), "v": sstVersion, "command": command + ((command == "record" && ["start", "stop", "status"].contains(rest.first ?? "")) ? " " + rest[0] : ""),
        "args": UsageLog.redact(rest), "exit_code": Int(exitCode.rawValue), "duration_ms": Int(Date().timeIntervalSince(started) * 1000),
        "media_seconds": result["media_seconds"] as? Double ?? 0, "host": Host.current().localizedName ?? ProcessInfo.processInfo.hostName, "pid": Int(getpid()),
        // No context means the key check (or arg parsing) failed: never attribute that run to the claimed agent.
        "agent": ctx?.agent ?? "unauthenticated", "run_id": ctx?.runId ?? "", "auth_mode": ctx?.authMode ?? "failed",
        "key_fp": (ctx?.keyFingerprint.map { $0 as Any }) ?? NSNull(),
    ]
    if ctx == nil { rec["claimed_agent"] = (CommandLine.arguments.firstIndex(of: "--agent").flatMap { i in i + 1 < CommandLine.arguments.count ? CommandLine.arguments[i + 1] : nil } ?? ProcessInfo.processInfo.environment["SST_AGENT"] ?? "unknown").lowercased() }
    if let o = result["output"] { rec["output"] = o }
    if let e = err { rec["error_kind"] = e["kind"]; rec["error"] = e["message"] }
    UsageLog.append(rec)
}
exit(exitCode.rawValue)
