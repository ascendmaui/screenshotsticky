import CryptoKit
import Foundation

/// WS2 client side: verify per-agent keys against the VPS agent-broker and sync the local ledger up.
/// Broker: SST_BROKER_URL (default https://agent-broker.srv1090862.hstgr.cloud), routes /v1/sst/*.
enum BrokerClient {
    static var baseURL: String {
        (ProcessInfo.processInfo.environment["SST_BROKER_URL"] ?? "https://agent-broker.srv1090862.hstgr.cloud")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Blocking JSON request (CLI context). Returns (status, body) or throws on transport error.
    static func request(_ method: String, _ path: String, key: String, body: Any? = nil, timeout: Double = 15) throws -> (Int, JSON) {
        guard let url = URL(string: baseURL + path) else { throw SSTError.usage("bad SST_BROKER_URL") }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let sem = DispatchSemaphore(value: 0)
        var out: (Int, JSON)? = nil
        var err: Error? = nil
        URLSession.shared.dataTask(with: req) { data, resp, e in
            if let e { err = e } else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                out = (code, (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? JSON) ?? [:])
            }
            sem.signal()
        }.resume()
        sem.wait()
        if let err { throw SSTError(code: .failure, kind: "broker_unreachable", message: err.localizedDescription) }
        return out!
    }

    // MARK: verification with a short local cache (fingerprint -> agent), so every command doesn't hit the network.
    static var cacheFile: URL { UsageLog.dir.appendingPathComponent("verify-cache.json") }
    static let cacheTTL: Double = 600

    static func verify(apiKey: String, fp: String) -> (agent: String, mode: String)? {
        var cache = (try? JSONSerialization.jsonObject(with: Data(contentsOf: cacheFile))) as? [String: [String: Any]] ?? [:]
        if let c = cache[fp], let a = c["agent"] as? String, let t = c["at"] as? Double, Date().timeIntervalSince1970 - t < cacheTTL {
            return (a, "verified-cached")
        }
        guard let (code, body) = try? request("POST", "/v1/sst/verify", key: apiKey, timeout: 8) else { return nil }
        if code == 200, let a = body["agent"] as? String {
            cache[fp] = ["agent": a, "at": Date().timeIntervalSince1970]
            try? FileManager.default.createDirectory(at: UsageLog.dir, withIntermediateDirectories: true)
            if let d = try? JSONSerialization.data(withJSONObject: cache) { try? d.write(to: cacheFile, options: .atomic); chmod(cacheFile.path, 0o600) }
            return (a, "verified")
        }
        if code == 401 { cache[fp] = nil; return ("", "rejected") }
        return nil
    }
}

/// Verifying provider: SST_API_KEY is checked against the broker; the broker's answer (not the claim) is the identity.
struct BrokerAuth: AuthProvider {
    func authenticate(agent: String, apiKey: String?) throws -> AgentContext {
        let require = ProcessInfo.processInfo.environment["SST_REQUIRE_AUTH"] == "1"
        let rid = ProcessInfo.processInfo.environment["SST_RUN_ID"] ?? UUID().uuidString.lowercased()
        guard let k = apiKey, !k.isEmpty else {
            if require { throw SSTError(code: .auth, kind: "auth_required", message: "SST_REQUIRE_AUTH=1 but no SST_API_KEY set",
                                        hint: "export SST_API_KEY=<per-agent key from the broker>") }
            return AgentContext(agent: agent, keyFingerprint: nil, authMode: "none", runId: rid)
        }
        let fp = "sha256:" + SHA256.hash(data: Data(k.utf8)).map { String(format: "%02x", $0) }.joined().prefix(12)
        switch BrokerClient.verify(apiKey: k, fp: fp) {
        case let (a, mode)? where mode != "rejected":
            if agent != "unknown" && agent != a { Out.log("warning: --agent/SST_AGENT '\(agent)' differs from key owner '\(a)'; using '\(a)'") }
            return AgentContext(agent: a, keyFingerprint: fp, authMode: mode, runId: rid)
        case (_, "rejected")?:
            throw SSTError(code: .auth, kind: "auth_rejected", message: "broker rejected SST_API_KEY (invalid or revoked)", hint: "ask the operator for a new key")
        default:
            if require { throw SSTError(code: .auth, kind: "auth_unverifiable", message: "broker unreachable and no cached verification",
                                        hint: "check network / SST_BROKER_URL; or unset SST_REQUIRE_AUTH for offline use") }
            return AgentContext(agent: agent, keyFingerprint: fp, authMode: "unverified-offline", runId: rid)
        }
    }
}

/// `sst sync [--dry-run] [--batch 500]`: upload this agent's ledger lines to the broker (idempotent server-side).
/// Each agent keeps its own byte cursor, so several agents sharing one Mac ledger each sync only their own lines.
public func cmdSync(_ args: Args, ctx: AgentContext) throws -> JSON {
    guard let key = ProcessInfo.processInfo.environment["SST_API_KEY"], !key.isEmpty else {
        throw SSTError(code: .auth, kind: "auth_required", message: "sync needs SST_API_KEY")
    }
    guard ctx.authMode.hasPrefix("verified") else {
        throw SSTError(code: .auth, kind: "auth_unverified", message: "key not verified by broker (mode \(ctx.authMode))")
    }
    let cursorFile = UsageLog.dir.appendingPathComponent("sync-cursor-\(ctx.agent).txt")
    let start = UInt64((try? String(contentsOf: cursorFile, encoding: .utf8)).flatMap { UInt64($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0)
    guard let fh = try? FileHandle(forReadingFrom: UsageLog.file) else { return ["ok": true, "uploaded": 0, "note": "no ledger yet"] }
    defer { try? fh.close() }
    let size = (try? fh.seekToEnd()) ?? 0
    let from = start <= size ? start : 0
    try fh.seek(toOffset: from)
    let data = fh.readDataToEndOfFile()
    // only complete lines
    guard let lastNL = data.lastIndex(of: 0x0a) else { return ["ok": true, "uploaded": 0, "pending_bytes": data.count] }
    let complete = data[data.startIndex...lastNL]
    let lines = complete.split(separator: 0x0a)
    guard let currentFp = ctx.keyFingerprint else {
        throw SSTError(code: .auth, kind: "auth_unverified", message: "no key fingerprint for this run")
    }
    let parsed: [JSON] = lines.compactMap { (try? JSONSerialization.jsonObject(with: Data($0))) as? JSON }
    let mine = syncEligible(parsed, keyFp: currentFp)
    let skipped = parsed.count - mine.count
    let batch = try args.int("batch") ?? 500
    if args.has("dry-run") { return ["ok": true, "dry_run": true, "would_upload": mine.count, "skipped_not_this_key": skipped, "agent": ctx.agent, "from_offset": Int(from)] }
    var inserted = 0, dup = 0, rejected = 0
    var i = 0
    while i < mine.count {
        let chunk = Array(mine[i..<min(i + batch, mine.count)])
        let (code, body) = try BrokerClient.request("POST", "/v1/sst/usage", key: key, body: ["records": chunk], timeout: 30)
        guard code == 200 else { throw SSTError.failure("broker ingest HTTP \(code): \(body["error"] ?? "")") }
        inserted += body["inserted"] as? Int ?? 0; dup += body["duplicates"] as? Int ?? 0; rejected += (body["rejected"] as? [Any])?.count ?? 0
        i += batch
    }
    let newOffset = from + UInt64(complete.count)
    try String(newOffset).write(to: cursorFile, atomically: true, encoding: .utf8)
    return ["ok": true, "agent": ctx.agent, "scanned_lines": lines.count, "uploaded": mine.count, "skipped_not_this_key": skipped, "inserted": inserted,
            "duplicates": dup, "rejected": rejected, "cursor": Int(newOffset), "broker": BrokerClient.baseURL]
}

/// Only ledger records signed with the key doing the upload are eligible: unauthenticated runs,
/// keyless runs, and runs made with another agent's (or a rotated) key are never uploaded under this key.
func syncEligible(_ recs: [JSON], keyFp: String) -> [JSON] {
    recs.filter { ($0["key_fp"] as? String) == keyFp && ($0["command"] as? String) != "sync" }
}
