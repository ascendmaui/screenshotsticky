import Foundation

public let sstVersion = "1.5.0"

/// Exit codes are part of the agent contract. Never renumber.
public enum ExitCode: Int32 {
    case ok = 0
    case failure = 1          // runtime failure (encoder, IO, etc.)
    case usage = 2            // bad arguments
    case permission = 3       // TCC: Screen Recording / Microphone not granted
    case noDevice = 4         // no display / window / mic found
    case auth = 6             // agent auth failed (WS2)
    case timeout = 7          // an action or wait timed out
}

public struct SSTError: Error, CustomStringConvertible {
    public let code: ExitCode
    public let kind: String
    public let message: String
    public var hint: String?
    public var description: String { "\(kind): \(message)" }

    public init(code: ExitCode, kind: String, message: String, hint: String? = nil) {
        self.code = code
        self.kind = kind
        self.message = message
        self.hint = hint
    }

    public static func usage(_ m: String) -> SSTError {
        SSTError(code: .usage, kind: "usage", message: m, hint: "run `sst --help`")
    }
    public static func failure(_ m: String) -> SSTError {
        SSTError(code: .failure, kind: "failure", message: m)
    }
    public static func permission(_ which: String) -> SSTError {
        SSTError(
            code: .permission,
            kind: "permission_denied",
            message: "\(which) permission is not granted to the process that launched sst.",
            hint: "Human step: System Settings > Privacy & Security > \(which) > enable the host app (Terminal/iTerm/Cursor/agent runner) that runs sst, then restart that app. `sst doctor --request` triggers the macOS prompt."
        )
    }
    public static func noDevice(_ m: String) -> SSTError {
        SSTError(code: .noDevice, kind: "no_device", message: m)
    }
}

/// JSON value helper so every command emits one machine-readable object.
public typealias JSON = [String: Any]

public enum Out {
    public static var json = false
    public static var quiet = false

    public static func emit(_ obj: JSON) {
        if json {
            let data = try! JSONSerialization.data(withJSONObject: sanitize(obj), options: [.sortedKeys])
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write("\n".data(using: .utf8)!)
        } else {
            let data = try! JSONSerialization.data(withJSONObject: sanitize(obj), options: [.sortedKeys, .prettyPrinted])
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write("\n".data(using: .utf8)!)
        }
    }

    public static func log(_ s: String) {
        guard !quiet else { return }
        FileHandle.standardError.write(("sst: " + s + "\n").data(using: .utf8)!)
    }

    public static func sanitize(_ v: Any) -> Any {
        if let n = v as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        switch v {
        case let d as [String: Any]: return d.mapValues { sanitize($0) }
        case let a as [Any]: return a.map { sanitize($0) }
        case let u as URL: return u.path
        case let d as Double: return d.isFinite ? (d * 1000).rounded() / 1000 : 0
        case let c as CGFloat: return sanitize(Double(c))
        case let date as Date: return ISO8601DateFormatter().string(from: date)
        case is String, is Int, is Int32, is Int64, is Bool, is NSNull: return v
        default: return String(describing: v)
        }
    }
}
