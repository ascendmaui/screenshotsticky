import Foundation

/// Minimal, dependency-free argument parser:
/// `--key value`, `--key=value`, `--flag`, `--opt-flag [value]`, repeatable `--input value`, `-o value`, `-q`, `-h`, positionals.
public struct Args {
    public var positionals: [String] = []
    public var options: [String: String] = [:]
    public var multiOptions: [String: [String]] = [:]
    public var flags: Set<String> = []

    public static let boolFlags: Set<String> = [
        "json", "quiet",
        "system-audio", "no-system-audio",
        "no-mic", "no-screen",
        "no-cursor", "request", "dry-run",
        "fallback-slides", "help", "plan", "keep-parts", "detach", "wait"
    ]

    /// Flags that work either as a bare boolean (`--mic`) or with an optional value (`--mic "USB Mic"` / `--mic=USB`).
    public static let optionalValueFlags: Set<String> = ["mic"]

    /// Value options that may be specified multiple times (`--input A --input B`).
    public static let repeatableOptions: Set<String> = ["input"]

    /// Reserved subcommands that should not be swallowed as an optional value for `--mic` if no positional has been seen yet.
    private static let recordSubcommands: Set<String> = ["start", "stop", "status"]

    public init(_ raw: [String]) throws {
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a == "--" {
                positionals += raw[(i + 1)...]
                break
            }
            if a.hasPrefix("--") {
                let key = String(a.dropFirst(2))
                if let eq = key.firstIndex(of: "=") {
                    let name = String(key[..<eq])
                    let val = String(key[key.index(after: eq)...])
                    if Args.optionalValueFlags.contains(name) {
                        flags.insert(name)
                        if name == "mic" { flags.remove("no-mic") }
                        if !val.isEmpty { options[name] = val }
                    } else if Args.repeatableOptions.contains(name) {
                        guard !val.isEmpty else { throw SSTError.usage("--\(name) needs a non-empty value") }
                        multiOptions[name, default: []].append(val)
                        options[name] = val
                    } else {
                        options[name] = val
                    }
                } else if Args.optionalValueFlags.contains(key) {
                    flags.insert(key)
                    if key == "mic" { flags.remove("no-mic") }
                    // Consume the next token as a device selector only if it doesn't look like another flag
                    // and isn't a leading record subcommand (`start`/`stop`/`status`).
                    if i + 1 < raw.count {
                        let next = raw[i + 1]
                        let isFlag = next.hasPrefix("-")
                        let isLeadingSubcommand = positionals.isEmpty && Args.recordSubcommands.contains(next)
                        if !isFlag && !isLeadingSubcommand {
                            i += 1
                            options[key] = next
                        }
                    }
                } else if Args.boolFlags.contains(key) {
                    flags.insert(key)
                    switch key {
                    case "no-mic":
                        flags.remove("mic")
                        options.removeValue(forKey: "mic")
                        options.removeValue(forKey: "mic-device")
                    case "system-audio":
                        flags.remove("no-system-audio")
                    case "no-system-audio":
                        flags.remove("system-audio")
                    default:
                        break
                    }
                } else if Args.repeatableOptions.contains(key) {
                    guard i + 1 < raw.count, !raw[i + 1].hasPrefix("--") else {
                        throw SSTError.usage("--\(key) needs a value")
                    }
                    i += 1
                    multiOptions[key, default: []].append(raw[i])
                    options[key] = raw[i]
                } else {
                    guard i + 1 < raw.count, !raw[i + 1].hasPrefix("--") else {
                        throw SSTError.usage("--\(key) needs a value")
                    }
                    i += 1
                    options[key] = raw[i]
                    if key == "mic-device" {
                        flags.remove("no-mic")
                    }
                }
            } else if a == "-o" {
                guard i + 1 < raw.count else { throw SSTError.usage("-o needs a value") }
                i += 1
                options["output"] = raw[i]
            } else if a.hasPrefix("-o=") {
                let val = String(a.dropFirst(3))
                guard !val.isEmpty else { throw SSTError.usage("-o needs a value") }
                options["output"] = val
            } else if a == "-q" {
                flags.insert("quiet")
            } else if a == "-h" {
                flags.insert("help")
            } else {
                positionals.append(a)
            }
            i += 1
        }
    }

    public func opt(_ k: String) -> String? { options[k] }
    public func opts(_ k: String) -> [String] { multiOptions[k] ?? (options[k].map { [$0] } ?? []) }
    public func has(_ k: String) -> Bool { flags.contains(k) }

    public func double(_ k: String) throws -> Double? {
        guard let s = options[k] else { return nil }
        guard let d = Double(s) else { throw SSTError.usage("--\(k) must be a number, got \(s)") }
        return d
    }

    public func int(_ k: String) throws -> Int? {
        guard let s = options[k] else { return nil }
        guard let d = Int(s) else { throw SSTError.usage("--\(k) must be an integer, got \(s)") }
        return d
    }

    public func output(default def: String) -> URL {
        URL(fileURLWithPath: ((options["output"] ?? def) as NSString).expandingTildeInPath).standardizedFileURL
    }
}

public func parseRect(_ s: String) throws -> CGRect {
    let p = s.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard p.count == 4, p.allSatisfy({ $0 != nil }) else {
        throw SSTError.usage("--region must be x,y,w,h (points, top-left origin of the display)")
    }
    return CGRect(x: p[0]!, y: p[1]!, width: p[2]!, height: p[3]!)
}

public func parseSize(_ s: String) throws -> CGSize {
    let p = s.lowercased().split(separator: "x").compactMap { Int($0) }
    guard p.count == 2, p[0] > 0, p[1] > 0 else {
        throw SSTError.usage("size must be WxH, e.g. 1920x1080")
    }
    return CGSize(width: p[0], height: p[1])
}

public func timestamp() -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: Date())
}

public func defaultPicturesDir() -> URL {
    let u = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Pictures/ScreenshotSticky")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

public func defaultMoviesDir() -> URL {
    let u = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Movies/ScreenshotSticky")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}

public func defaultMediaDir() -> URL {
    defaultMoviesDir()
}

public func ensureParent(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
}
