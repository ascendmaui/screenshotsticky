import AppKit
import AVFoundation
import CoreGraphics
import ScreenCaptureKit
import UniformTypeIdentifiers

enum Permissions {
    static func screen() -> Bool { CGPreflightScreenCaptureAccess() }
    static func mic() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "granted"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not_determined"
        @unknown default: return "unknown"
        }
    }
    static func requireScreen() throws { if !screen() { throw SSTError.permission("Screen Recording") } }
    static func requireMic() throws { if mic() != "granted" { throw SSTError.permission("Microphone") } }
}

/// Which host app TCC will attribute us to (the "responsible process"), best effort for the doctor report.
func responsibleHostGuess() -> String {
    let env = ProcessInfo.processInfo.environment
    if let t = env["TERM_PROGRAM"] { return t }
    if env["CURSOR_TRACE_ID"] != nil { return "Cursor" }
    var ppid = getppid()
    for _ in 0..<6 {
        var info = proc_bsdinfo()
        let n = proc_pidinfo(ppid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard n > 0 else { break }
        let name = withUnsafePointer(to: &info.pbi_comm) { $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) } }
        if !["zsh", "bash", "sh", "sst", "login", "fish", "env"].contains(name) { return name }
        ppid = pid_t(info.pbi_ppid)
        if ppid <= 1 { break }
    }
    return "unknown"
}

func cmdDoctor(_ args: Args) async throws -> JSON {
    if args.has("request") {
        if !Permissions.screen() { _ = CGRequestScreenCaptureAccess() }
        if Permissions.mic() == "not_determined" { _ = await AVCaptureDevice.requestAccess(for: .audio) }
    }
    var displays: [JSON] = []
    var shareableError: String? = nil
    if Permissions.screen() {
        do {
            let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            displays = c.displays.enumerated().map { i, d in ["index": i + 1, "id": Int(d.displayID), "width": d.width, "height": d.height] }
        } catch { shareableError = "\(error.localizedDescription)" }
    }
    let mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    let voices = (try? runTool("/usr/bin/say", ["-v", "?"]).out.split(separator: "\n").count) ?? 0
    let os = ProcessInfo.processInfo.operatingSystemVersion
    let ok = Permissions.screen() && Permissions.mic() == "granted"
    var r: JSON = [
        "ok": ok, "version": sstVersion,
        "macos": "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)",
        "host_app": responsibleHostGuess(),
        "permissions": ["screen_recording": Permissions.screen() ? "granted" : "not_granted", "microphone": Permissions.mic()],
        "displays": displays, "microphones": mics.map { ["id": $0.uniqueID, "name": $0.localizedName] },
        "tts_voices": voices, "ledger": UsageLog.file.path, "media_dir": defaultMediaDir().path,
    ]
    if let e = shareableError { r["shareable_content_error"] = e }
    if !ok {
        r["next_steps"] = "Human step (once per Mac per host app): System Settings > Privacy & Security > Screen Recording and Microphone > enable '\(responsibleHostGuess())', then relaunch it. Or run `sst doctor --request` from that app to trigger the prompts."
    }
    return r
}

func shareable() async throws -> SCShareableContent {
    try Permissions.requireScreen()
    do {
        return try await withCaptureLock(timeout: 30) {
            try await withTimeout(15, "SCShareableContent") { try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) }
        }
    }
    catch let e as SSTError { throw e }
    catch { throw SSTError(code: .permission, kind: "shareable_content", message: error.localizedDescription,
                           hint: "Toggle Screen Recording off/on for the host app and relaunch it.") }
}

func pickDisplay(_ c: SCShareableContent, _ args: Args) throws -> SCDisplay {
    if let idx = try args.int("display") {
        guard idx >= 1, idx <= c.displays.count else { throw SSTError.noDevice("display \(idx) not found (have \(c.displays.count))") }
        return c.displays[idx - 1]
    }
    let main = CGMainDisplayID()
    guard let d = c.displays.first(where: { $0.displayID == main }) ?? c.displays.first else { throw SSTError.noDevice("no display") }
    return d
}

func cmdList(_ args: Args) async throws -> JSON {
    let what = args.positionals.first ?? "displays"
    switch what {
    case "mics", "microphones":
        let mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        return ["ok": true, "microphones": mics.map { ["id": $0.uniqueID, "name": $0.localizedName] }]
    case "voices":
        let out = try runTool("/usr/bin/say", ["-v", "?"]).out
        let v = out.split(separator: "\n").map { line -> JSON in
            let parts = line.components(separatedBy: "#")
            let head = parts[0].trimmingCharacters(in: .whitespaces)
            let name = head.components(separatedBy: "  ").first ?? head
            return ["name": name.trimmingCharacters(in: .whitespaces), "locale": head.components(separatedBy: " ").last ?? ""]
        }
        return ["ok": true, "voices": v]
    case "displays":
        let c = try await shareable()
        return ["ok": true, "displays": c.displays.enumerated().map { i, d in
            ["index": i + 1, "id": Int(d.displayID), "width": d.width, "height": d.height, "main": d.displayID == CGMainDisplayID()] }]
    case "windows":
        let c = try await shareable()
        let w = c.windows.filter { $0.isOnScreen && $0.frame.width > 40 && $0.frame.height > 40 && $0.windowLayer == 0 }
        return ["ok": true, "windows": w.map { ["id": Int($0.windowID), "app": $0.owningApplication?.applicationName ?? "",
                                                 "bundle_id": $0.owningApplication?.bundleIdentifier ?? "", "title": $0.title ?? "",
                                                 "frame": [$0.frame.origin.x, $0.frame.origin.y, $0.frame.width, $0.frame.height]] }]
    default:
        throw SSTError.usage("list displays|windows|mics|voices")
    }
}

/// Build a content filter from --window ID | --app BUNDLE | --display N, plus optional --region in display points.
struct CaptureTarget {
    let filter: SCContentFilter
    let sourceRect: CGRect?
    let pixelSize: CGSize
    let description: String
}

func resolveTarget(_ c: SCShareableContent, _ args: Args) throws -> CaptureTarget {
    if let w = try args.int("window") {
        guard let win = c.windows.first(where: { Int($0.windowID) == w }) else { throw SSTError.noDevice("window \(w) not found; see `sst list windows`") }
        let f = SCContentFilter(desktopIndependentWindow: win)
        let s = CGFloat(f.pointPixelScale)
        return CaptureTarget(filter: f, sourceRect: nil, pixelSize: CGSize(width: win.frame.width * s, height: win.frame.height * s),
                             description: "window \(w) (\(win.owningApplication?.applicationName ?? "?"))")
    }
    let display = try pickDisplay(c, args)
    let f: SCContentFilter
    if let bundle = args.opt("app") {
        let apps = c.applications.filter { $0.bundleIdentifier == bundle }
        guard !apps.isEmpty else { throw SSTError.noDevice("app \(bundle) has no on-screen windows") }
        f = SCContentFilter(display: display, including: apps, exceptingWindows: [])
    } else {
        f = SCContentFilter(display: display, excludingWindows: [])
    }
    let s = CGFloat(f.pointPixelScale)
    if let r = args.opt("region") {
        let rect = try parseRect(r).integral
        let bounds = CGRect(x: 0, y: 0, width: display.width, height: display.height)
        guard bounds.contains(rect) else { throw SSTError.usage("region \(rect) is outside display \(display.width)x\(display.height) points") }
        return CaptureTarget(filter: f, sourceRect: rect, pixelSize: CGSize(width: rect.width * s, height: rect.height * s),
                             description: "region \(r) on display \(display.displayID)")
    }
    return CaptureTarget(filter: f, sourceRect: nil, pixelSize: CGSize(width: CGFloat(display.width) * s, height: CGFloat(display.height) * s),
                         description: "display \(display.displayID)")
}

func writePNG(_ img: CGImage, to url: URL) throws {
    try ensureParent(url)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw SSTError.failure("cannot create \(url.path)") }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { throw SSTError.failure("PNG write failed") }
}

/// Process-lifetime capture lock: held until this process exits (kernel drops the flock), because on macOS 26
/// a second process's SCScreenshotManager call stalls while another short-lived sst process tears down its
/// ScreenCaptureKit session under the same responsible host app.
var processCaptureLockFD: Int32 = -1
var daemonMode = false
func acquireProcessCaptureLock(timeout: Double) async throws {
    guard processCaptureLockFD < 0, !daemonMode else { return }
    try? FileManager.default.createDirectory(at: UsageLog.dir, withIntermediateDirectories: true)
    let fd = open(UsageLog.dir.appendingPathComponent("sck.lock").path, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { return }
    let deadline = Date().addingTimeInterval(timeout)
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        if Date() > deadline { close(fd); throw SSTError(code: .timeout, kind: "timeout", message: "another sst capture held the lock for \(Int(timeout))s") }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    processCaptureLockFD = fd
}

/// Release early (used once a recording is steadily running so other agents can start theirs).
func releaseProcessCaptureLock(settle: Double = 0.5) async {
    guard processCaptureLockFD >= 0 else { return }
    try? await Task.sleep(nanoseconds: UInt64(settle * 1e9))
    flock(processCaptureLockFD, LOCK_UN); close(processCaptureLockFD); processCaptureLockFD = -1
}

func cmdCapture(_ args: Args) async throws -> JSON {
    try await acquireProcessCaptureLock(timeout: 60)
    let c = try await shareable()
    let t = try resolveTarget(c, args)
    let cfg = SCStreamConfiguration()
    if let r = t.sourceRect { cfg.sourceRect = r }
    cfg.width = max(2, Int(t.pixelSize.width)); cfg.height = max(2, Int(t.pixelSize.height))
    cfg.showsCursor = !args.has("no-cursor")
    let started = Date()
    let filter = t.filter
    var attempts = 0
    var img: CGImage
    while true {
        attempts += 1
        do {
            img = try await withCaptureLock(timeout: 30) {
                try await withTimeout(8, "SCScreenshotManager.captureImage") { try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) }
            }
            break
        } catch let e as SSTError where e.code == .timeout && attempts < 3 {
            Out.log("capture stalled (attempt \(attempts)), retrying")
            try await Task.sleep(nanoseconds: 300_000_000)
        }
    }
    let url = args.output(default: defaultMediaDir().appendingPathComponent("capture-\(timestamp()).png").path)
    try writePNG(img, to: url)
    return ["ok": true, "output": url, "width": img.width, "height": img.height, "target": t.description, "attempts": attempts,
            "elapsed_ms": Int(Date().timeIntervalSince(started) * 1000)]
}

// MARK: - Concurrency guards
// Field finding (MacBook Max, macOS 26.3): 5 processes calling SCScreenshotManager at the same instant can wedge
// ScreenCaptureKit/ReplayKit callbacks so captureImage never returns. We serialise the short SCK control calls across
// processes with an flock (recordings themselves still run concurrently) and put a hard timeout on each call.

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock(); private var done = false
    func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
}

/// Races `op` against a timer with unstructured tasks, so a wedged SCK continuation can't block us
/// (a task group would wait for the hung child forever).
func withTimeout<T>(_ seconds: Double, _ what: String, _ op: @escaping () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let once = OnceFlag()
        Task {
            do { let v = try await op(); if once.claim() { cont.resume(returning: v) } }
            catch { if once.claim() { cont.resume(throwing: error) } }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
            if once.claim() {
                cont.resume(throwing: SSTError(code: .timeout, kind: "timeout", message: "\(what) did not return within \(Int(seconds))s",
                                               hint: "ScreenCaptureKit stalled; retry once. If it repeats, toggle Screen Recording for the host app."))
            }
        }
    }
}

func withCaptureLock<T>(timeout: Double, _ op: () async throws -> T) async throws -> T {
    try? FileManager.default.createDirectory(at: UsageLog.dir, withIntermediateDirectories: true)
    let fd = open(UsageLog.dir.appendingPathComponent("capture.lock").path, O_RDWR | O_CREAT, 0o600)
    guard fd >= 0 else { return try await op() }
    defer { close(fd) }
    let deadline = Date().addingTimeInterval(timeout)
    while flock(fd, LOCK_EX | LOCK_NB) != 0 {
        if Date() > deadline { throw SSTError(code: .timeout, kind: "timeout", message: "capture lock busy for \(Int(timeout))s") }
        try await Task.sleep(nanoseconds: 25_000_000)
    }
    defer { flock(fd, LOCK_UN) }
    return try await op()
}
