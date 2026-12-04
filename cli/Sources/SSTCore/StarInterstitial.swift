import Darwin
import Foundation

/// Inputs to the pure decision function that determines whether the one-time star interstitial should show.
public struct StarInterstitialContext: Equatable, Sendable {
    public let exitCode: Int32
    public let isJSON: Bool
    public let isQuiet: Bool
    public let stdinIsTTY: Bool
    public let stdoutIsTTY: Bool
    public let stderrIsTTY: Bool
    public let environment: [String: String]
    public let alreadyShown: Bool

    public init(
        exitCode: Int32,
        isJSON: Bool,
        isQuiet: Bool,
        stdinIsTTY: Bool,
        stdoutIsTTY: Bool,
        stderrIsTTY: Bool,
        environment: [String: String],
        alreadyShown: Bool
    ) {
        self.exitCode = exitCode
        self.isJSON = isJSON
        self.isQuiet = isQuiet
        self.stdinIsTTY = stdinIsTTY
        self.stdoutIsTTY = stdoutIsTTY
        self.stderrIsTTY = stderrIsTTY
        self.environment = environment
        self.alreadyShown = alreadyShown
    }
}

/// Honor-system, once-ever, never-blocking GitHub star interstitial printed to stderr
/// after the first successful interactive `sst` invocation.
public enum StarInterstitial {
    public static let repoURL = "https://github.com/ascendmaui/screenshotsticky"
    public static let defaultTimeoutSeconds: TimeInterval = 30.0

    /// Resolves the persisted shown-flag file path, honoring `SST_HOME`, then `XDG_CONFIG_HOME`,
    /// then `~/.config/screenshotsticky/sst-star-shown`.
    public static func flagFileURL(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let sstHome = environment["SST_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !sstHome.isEmpty {
            return URL(fileURLWithPath: (sstHome as NSString).expandingTildeInPath)
                .appendingPathComponent("sst-star-shown")
        }
        if let xdg = environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !xdg.isEmpty {
            return URL(fileURLWithPath: (xdg as NSString).expandingTildeInPath)
                .appendingPathComponent("screenshotsticky/sst-star-shown")
        }
        return homeDirectory
            .appendingPathComponent(".config/screenshotsticky/sst-star-shown")
    }

    private static func isEnvFlagEnabled(_ raw: String?) -> Bool {
        guard let v = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return false }
        let lower = v.lowercased()
        return lower != "0" && lower != "false" && lower != "no"
    }

    /// Pure decision function: returns true iff the interstitial should be displayed.
    public static func shouldShow(_ ctx: StarInterstitialContext) -> Bool {
        guard ctx.exitCode == 0 else { return false }
        guard !ctx.alreadyShown else { return false }
        guard !ctx.isJSON, !ctx.isQuiet else { return false }
        guard ctx.stdinIsTTY && ctx.stdoutIsTTY && ctx.stderrIsTTY else { return false }
        if isEnvFlagEnabled(ctx.environment["CI"]) { return false }
        if isEnvFlagEnabled(ctx.environment["SST_NO_STAR"]) { return false }
        return true
    }

    /// Renders a centered box for the terminal. Always exact-width aligned.
    public static func renderBox(terminalWidth: Int = currentTerminalWidth()) -> String {
        let innerWidth = 54
        let boxWidth = innerWidth + 2
        let leftPadCount = max(0, (terminalWidth - boxWidth) / 2)
        let pad = String(repeating: " ", count: leftPadCount)

        func center(_ text: String) -> String {
            let count = text.count
            guard count < innerWidth else { return String(text.prefix(innerWidth)) }
            let left = (innerWidth - count) / 2
            let right = innerWidth - count - left
            return String(repeating: " ", count: left) + text + String(repeating: " ", count: right)
        }

        func leftRight(_ leftText: String, _ rightText: String, margin: Int = 2) -> String {
            let m = String(repeating: " ", count: margin)
            let gap = max(1, innerWidth - margin * 2 - leftText.count - rightText.count)
            let line = m + leftText + String(repeating: " ", count: gap) + rightText + m
            if line.count < innerWidth {
                return line + String(repeating: " ", count: innerWidth - line.count)
            }
            return String(line.prefix(innerWidth))
        }

        let top = pad + "┌" + String(repeating: "─", count: innerWidth) + "┐"
        let empty = pad + "│" + String(repeating: " ", count: innerWidth) + "│"
        let bottom = pad + "└" + String(repeating: "─", count: innerWidth) + "┘"

        let lines = [
            "",
            top,
            empty,
            pad + "│" + center("★  Star to continue  ★") + "│",
            empty,
            pad + "│" + center("If sst saved you time, a star helps others find it:") + "│",
            pad + "│" + center(repoURL) + "│",
            empty,
            pad + "│" + leftRight("Press any key to continue", "[skip]") + "│",
            bottom,
            "",
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    public static func currentTerminalWidth() -> Int {
        var ws = winsize()
        if ioctl(STDERR_FILENO, TIOCGWINSZ, &ws) == 0, ws.ws_col >= 58 {
            return Int(ws.ws_col)
        }
        return 80
    }

    /// Waits for a single keypress on stdin in raw mode (restoring terminal settings on exit)
    /// or returns after `timeoutSeconds`. Never throws, never blocks past the timeout.
    @discardableResult
    public static func waitForSingleKey(timeoutSeconds: TimeInterval = defaultTimeoutSeconds) -> Bool {
        var orig = termios()
        guard tcgetattr(STDIN_FILENO, &orig) == 0 else { return false }
        var raw = orig
        raw.c_lflag &= ~UInt(ICANON | ECHO)
        withUnsafeMutableBytes(of: &raw.c_cc) { buf in
            buf[Int(VMIN)] = 0
            buf[Int(VTIME)] = 0
        }
        guard tcsetattr(STDIN_FILENO, TCSANOW, &raw) == 0 else { return false }
        defer { _ = tcsetattr(STDIN_FILENO, TCSANOW, &orig) }

        var pfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        let timeoutMs = Int32(max(0, min(timeoutSeconds * 1000.0, Double(Int32.max))))
        let ready = poll(&pfd, 1, timeoutMs)
        guard ready > 0, (pfd.revents & Int16(POLLIN)) != 0 else { return false }

        var byte: UInt8 = 0
        let n = read(STDIN_FILENO, &byte, 1)
        // If user pressed an arrow/escape key, drain trailing escape-sequence bytes cleanly.
        if n == 1 && byte == 0x1B {
            var drainPfd = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
            while poll(&drainPfd, 1, 10) > 0 && (drainPfd.revents & Int16(POLLIN)) != 0 {
                var extra: UInt8 = 0
                if read(STDIN_FILENO, &extra, 1) <= 0 { break }
            }
        }
        return n > 0
    }

    /// Full orchestrated flow with injectable IO hooks for deterministic unit testing.
    /// Persists the flag file BEFORE waiting, prints to stderr only, and never touches stdout or exit code.
    @discardableResult
    public static func runIfNeeded(
        exitCode: Int32,
        isJSON: Bool,
        isQuiet: Bool,
        stdinIsTTY: Bool = isatty(STDIN_FILENO) != 0,
        stdoutIsTTY: Bool = isatty(STDOUT_FILENO) != 0,
        stderrIsTTY: Bool = isatty(STDERR_FILENO) != 0,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        flagFileURL: URL? = nil,
        terminalWidth: Int? = nil,
        timeoutSeconds: TimeInterval = defaultTimeoutSeconds,
        writeStderr: (String) -> Void = { text in
            if let data = text.data(using: .utf8) {
                FileHandle.standardError.write(data)
            }
        },
        waitForKey: (TimeInterval) -> Bool = { timeout in
            StarInterstitial.waitForSingleKey(timeoutSeconds: timeout)
        }
    ) -> Bool {
        let flagURL = flagFileURL ?? Self.flagFileURL(environment: environment)
        let alreadyShown = FileManager.default.fileExists(atPath: flagURL.path)
        let ctx = StarInterstitialContext(
            exitCode: exitCode,
            isJSON: isJSON,
            isQuiet: isQuiet,
            stdinIsTTY: stdinIsTTY,
            stdoutIsTTY: stdoutIsTTY,
            stderrIsTTY: stderrIsTTY,
            environment: environment,
            alreadyShown: alreadyShown
        )
        guard shouldShow(ctx) else { return false }

        // Persist BEFORE waiting so interrupting or exiting never causes it to show twice.
        try? FileManager.default.createDirectory(at: flagURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()) + "\n"
        try? stamp.write(to: flagURL, atomically: true, encoding: .utf8)

        let width = terminalWidth ?? currentTerminalWidth()
        writeStderr(renderBox(terminalWidth: width))
        _ = waitForKey(timeoutSeconds)
        return true
    }
}
