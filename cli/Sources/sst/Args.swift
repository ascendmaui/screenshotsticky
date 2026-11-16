import Foundation

/// Minimal, dependency-free argument parser: `--key value`, `--flag`, `-o value`, positionals.
struct Args {
    var positionals: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    static let boolFlags: Set<String> = ["json", "mic", "system-audio", "no-cursor", "request", "dry-run",
                                         "fallback-slides", "help", "plan", "keep-parts", "detach", "wait"]

    init(_ raw: [String]) throws {
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a == "--" { positionals += raw[(i+1)...]; break }
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if let eq = key.firstIndex(of: "=") {
                    options[String(key[..<eq])] = String(key[key.index(after: eq)...])
                } else if Args.boolFlags.contains(key) {
                    flags.insert(key)
                } else {
                    guard i + 1 < raw.count, !raw[i + 1].hasPrefix("--") else { throw SSTError.usage("--\(key) needs a value") }
                    i += 1
                    options[key] = raw[i]
                }

            } else if a == "-o" {
                guard i + 1 < raw.count else { throw SSTError.usage("-o needs a value") }
                i += 1; options["output"] = raw[i]
            } else if a == "-h" {
                flags.insert("help")
            } else {
                positionals.append(a)
            }
            i += 1
        }
    }

    func opt(_ k: String) -> String? { options[k] }
    func has(_ k: String) -> Bool { flags.contains(k) }
    func double(_ k: String) throws -> Double? {
        guard let s = options[k] else { return nil }
        guard let d = Double(s) else { throw SSTError.usage("--\(k) must be a number, got \(s)") }
        return d
    }
    func int(_ k: String) throws -> Int? {
        guard let s = options[k] else { return nil }
        guard let d = Int(s) else { throw SSTError.usage("--\(k) must be an integer, got \(s)") }
        return d
    }
    func output(default def: String) -> URL {
        URL(fileURLWithPath: ((options["output"] ?? def) as NSString).expandingTildeInPath).standardizedFileURL
    }
}

func parseRect(_ s: String) throws -> CGRect {
    let p = s.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard p.count == 4, p.allSatisfy({ $0 != nil }) else { throw SSTError.usage("--region must be x,y,w,h (points, top-left origin of the display)") }
    return CGRect(x: p[0]!, y: p[1]!, width: p[2]!, height: p[3]!)
}

func parseSize(_ s: String) throws -> CGSize {
    let p = s.lowercased().split(separator: "x").compactMap { Int($0) }
    guard p.count == 2, p[0] > 0, p[1] > 0 else { throw SSTError.usage("size must be WxH, e.g. 1920x1080") }
    return CGSize(width: p[0], height: p[1])
}

func timestamp() -> String {
    let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"; return f.string(from: Date())
}

func defaultMediaDir() -> URL {
    let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/ScreenshotSticky-CLI")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

func ensureParent(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
}
