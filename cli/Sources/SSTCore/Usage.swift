import CryptoKit
import Foundation

/// WS2 hook. Today: identify the calling agent and append every command to a local JSONL ledger.
/// WS2 swaps `LocalStubAuth` for a provider that verifies per-agent API keys against the store.
enum KnownAgent: String, CaseIterable {
    case claudeCode = "claude-code", chatgpt = "chatgpt", antigravity = "antigravity",
         grokBot = "grok-bot", supergrok = "supergrok", human = "human", unknown = "unknown"
}

public struct AgentContext {
    public let agent: String
    public let keyFingerprint: String?   // sha256(key) prefix; the key itself is never stored or printed
    public let authMode: String          // "unverified" (stub) | "verified" (WS2)
    public let runId: String
}

protocol AuthProvider {
    func authenticate(agent: String, apiKey: String?) throws -> AgentContext
}

struct LocalStubAuth: AuthProvider {
    func authenticate(agent: String, apiKey: String?) throws -> AgentContext {
        if ProcessInfo.processInfo.environment["SST_REQUIRE_AUTH"] == "1", (apiKey ?? "").isEmpty {
            throw SSTError(code: .auth, kind: "auth_required", message: "SST_REQUIRE_AUTH=1 but no SST_API_KEY set",
                           hint: "export SST_API_KEY=<per-agent key> (issued in WS2)")
        }
        var fp: String? = nil
        if let k = apiKey, !k.isEmpty {
            fp = "sha256:" + SHA256.hash(data: Data(k.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
        }
        let rid = ProcessInfo.processInfo.environment["SST_RUN_ID"] ?? UUID().uuidString.lowercased()
        return AgentContext(agent: agent, keyFingerprint: fp, authMode: "unverified", runId: rid)
    }
}

public enum UsageLog {
    public static var dir: URL {
        if let o = ProcessInfo.processInfo.environment["SST_HOME"] { return URL(fileURLWithPath: o) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ScreenshotSticky/cli")
    }
    public static var file: URL { dir.appendingPathComponent("usage.jsonl") }

    /// Append one JSON line atomically (O_APPEND + flock) so concurrent agents never interleave.
    public static func append(_ rec: JSON) {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: Out.sanitize(rec), options: [.sortedKeys]) + Data("\n".utf8)
            let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
            guard fd >= 0 else { return }
            defer { close(fd) }
            flock(fd, LOCK_EX)
            _ = data.withUnsafeBytes { write(fd, $0.baseAddress, data.count) }
            flock(fd, LOCK_UN)
        } catch {
            Out.log("usage log write failed: \(error)")
        }
    }

    /// Strip anything that looks like a secret from recorded args.
    public static func redact(_ args: [String]) -> [String] {
        var out: [String] = []
        var hideNext = false
        for a in args {
            if hideNext { out.append("[redacted]"); hideNext = false; continue }
            let l = a.lowercased()
            if l.hasPrefix("--api-key") || l.hasPrefix("--key") || l.hasPrefix("--token") {
                if a.contains("=") { out.append(String(a.split(separator: "=")[0]) + "=[redacted]") } else { out.append(a); hideNext = true }
                continue
            }
            out.append(a.count > 300 ? String(a.prefix(300)) + "…" : a)
        }
        return out
    }

    static func read() -> [JSON] {
        guard let s = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return s.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? JSON
        }
    }
}

public func resolveAgent(_ args: Args) throws -> AgentContext {
    let env = ProcessInfo.processInfo.environment
    let agent = (args.opt("agent") ?? env["SST_AGENT"] ?? "unknown").lowercased()
    if KnownAgent(rawValue: agent) == nil {
        Out.log("warning: unrecognized agent '\(agent)'; known: \(KnownAgent.allCases.map(\.rawValue).joined(separator: ", "))")
    }
    // WS2: verify against the broker when a key is present (or auth is required); otherwise local stub.
    if (env["SST_API_KEY"] ?? "").isEmpty == false || env["SST_REQUIRE_AUTH"] == "1", env["SST_OFFLINE"] != "1" {
        return try BrokerAuth().authenticate(agent: agent, apiKey: env["SST_API_KEY"])
    }
    return try LocalStubAuth().authenticate(agent: agent, apiKey: env["SST_API_KEY"])
}

/// `sst usage [--agent X] [--since ISO]` summarizes the ledger: counts, failures, media minutes per agent.
public func cmdUsage(_ args: Args) throws -> JSON {
    var recs = UsageLog.read()
    if let a = args.opt("agent") { recs = recs.filter { ($0["agent"] as? String) == a } }
    if let since = args.opt("since") { recs = recs.filter { (($0["ts"] as? String) ?? "") >= since } }
    var byAgent: [String: JSON] = [:]
    for r in recs {
        let a = r["agent"] as? String ?? "unknown"
        var s = byAgent[a] ?? ["commands": 0, "failures": 0, "media_seconds": 0.0, "by_command": [String: Int]()]
        s["commands"] = (s["commands"] as! Int) + 1
        if (r["exit_code"] as? Int ?? 0) != 0 { s["failures"] = (s["failures"] as! Int) + 1 }
        s["media_seconds"] = (s["media_seconds"] as! Double) + (r["media_seconds"] as? Double ?? 0)
        var bc = s["by_command"] as! [String: Int]
        bc[r["command"] as? String ?? "?", default: 0] += 1
        s["by_command"] = bc
        byAgent[a] = s
    }
    return ["ok": true, "ledger": UsageLog.file.path, "records": recs.count, "agents": byAgent,
            "tail": Array(recs.suffix(try args.int("tail") ?? 0))]
}
