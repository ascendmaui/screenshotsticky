import Foundation
import SSTCore
import XCTest

final class StarInterstitialTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sst-star-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeInteractiveContext(
        exitCode: Int32 = 0,
        isJSON: Bool = false,
        isQuiet: Bool = false,
        stdinIsTTY: Bool = true,
        stdoutIsTTY: Bool = true,
        stderrIsTTY: Bool = true,
        environment: [String: String] = [:],
        alreadyShown: Bool = false
    ) -> StarInterstitialContext {
        StarInterstitialContext(
            exitCode: exitCode,
            isJSON: isJSON,
            isQuiet: isQuiet,
            stdinIsTTY: stdinIsTTY,
            stdoutIsTTY: stdoutIsTTY,
            stderrIsTTY: stderrIsTTY,
            environment: environment,
            alreadyShown: alreadyShown
        )
    }

    func testShouldShowWhenFirstInteractiveSuccess() {
        let ctx = makeInteractiveContext()
        XCTAssertTrue(StarInterstitial.shouldShow(ctx))
    }

    func testNeverShowsOnFailure() {
        for code: Int32 in [1, 2, 3, 4, 6, 7] {
            let ctx = makeInteractiveContext(exitCode: code)
            XCTAssertFalse(StarInterstitial.shouldShow(ctx), "exit code \(code) must suppress interstitial")
        }
    }

    func testSuppressedForJSON() {
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(isJSON: true)))
    }

    func testSuppressedForQuiet() {
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(isQuiet: true)))
    }

    func testSuppressedWhenAnyStreamIsNonTTY() {
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(stdinIsTTY: false)))
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(stdoutIsTTY: false)))
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(stderrIsTTY: false)))
    }

    func testSuppressedInCI() {
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(environment: ["CI": "true"])))
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(environment: ["CI": "1"])))
        XCTAssertTrue(StarInterstitial.shouldShow(makeInteractiveContext(environment: ["CI": "0"])))
    }

    func testSuppressedWhenSSTNoStarSet() {
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(environment: ["SST_NO_STAR": "1"])))
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(environment: ["SST_NO_STAR": "true"])))
        XCTAssertTrue(StarInterstitial.shouldShow(makeInteractiveContext(environment: ["SST_NO_STAR": "0"])))
    }

    func testSuppressedWhenAlreadyShown() {
        XCTAssertFalse(StarInterstitial.shouldShow(makeInteractiveContext(alreadyShown: true)))
    }

    func testShowsOnlyOnceAndPersistsFlagBeforeWaiting() {
        let flagURL = tempDir.appendingPathComponent("config/sst-star-shown")
        var stderrChunks: [String] = []
        var waitCalls = 0
        var flagExistedBeforeWait = false

        let shownFirst = StarInterstitial.runIfNeeded(
            exitCode: 0,
            isJSON: false,
            isQuiet: false,
            stdinIsTTY: true,
            stdoutIsTTY: true,
            stderrIsTTY: true,
            environment: [:],
            flagFileURL: flagURL,
            terminalWidth: 80,
            timeoutSeconds: 30,
            writeStderr: { stderrChunks.append($0) },
            waitForKey: { _ in
                waitCalls += 1
                flagExistedBeforeWait = FileManager.default.fileExists(atPath: flagURL.path)
                return true
            }
        )

        XCTAssertTrue(shownFirst)
        XCTAssertEqual(waitCalls, 1)
        XCTAssertTrue(flagExistedBeforeWait, "shown flag must be persisted BEFORE waiting for input")
        XCTAssertTrue(FileManager.default.fileExists(atPath: flagURL.path))
        XCTAssertEqual(stderrChunks.count, 1)
        XCTAssertTrue(stderrChunks[0].contains("Star to continue"))
        XCTAssertTrue(stderrChunks[0].contains(StarInterstitial.repoURL))
        XCTAssertTrue(stderrChunks[0].contains("[skip]"))

        // Second invocation must NOT print, must NOT read stdin, and must return false.
        let shownSecond = StarInterstitial.runIfNeeded(
            exitCode: 0,
            isJSON: false,
            isQuiet: false,
            stdinIsTTY: true,
            stdoutIsTTY: true,
            stderrIsTTY: true,
            environment: [:],
            flagFileURL: flagURL,
            terminalWidth: 80,
            timeoutSeconds: 30,
            writeStderr: { _ in XCTFail("should not print on second run") },
            waitForKey: { _ in
                XCTFail("must not wait/read stdin on second run")
                return false
            }
        )
        XCTAssertFalse(shownSecond)
    }

    func testNonBlockingWhenSuppressedDoesNotReadStdinOrWriteFlag() {
        let flagURL = tempDir.appendingPathComponent("never-created/sst-star-shown")

        let scenarios: [(String, Int32, Bool, Bool, Bool, [String: String])] = [
            ("failure", 1, false, false, true, [:]),
            ("json", 0, true, false, true, [:]),
            ("quiet", 0, false, true, true, [:]),
            ("non-tty", 0, false, false, false, [:]),
            ("ci", 0, false, false, true, ["CI": "true"]),
            ("no-star", 0, false, false, true, ["SST_NO_STAR": "1"]),
        ]

        for (label, code, json, quiet, tty, env) in scenarios {
            let shown = StarInterstitial.runIfNeeded(
                exitCode: code,
                isJSON: json,
                isQuiet: quiet,
                stdinIsTTY: tty,
                stdoutIsTTY: tty,
                stderrIsTTY: tty,
                environment: env,
                flagFileURL: flagURL,
                terminalWidth: 80,
                timeoutSeconds: 30,
                writeStderr: { _ in XCTFail("[\(label)] must not write stderr when suppressed") },
                waitForKey: { _ in
                    XCTFail("[\(label)] must not wait/read stdin when suppressed")
                    return false
                }
            )
            XCTAssertFalse(shown, "[\(label)] should return false")
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: flagURL.path),
                "[\(label)] must not persist flag file when suppressed"
            )
        }
    }

    func testFlagFileURLRespectsSSTHomeAndXDGConfigHome() {
        let fakeHome = URL(fileURLWithPath: "/tmp/fake-home")
        let defaultPath = StarInterstitial.flagFileURL(environment: [:], homeDirectory: fakeHome)
        XCTAssertEqual(defaultPath.path, "/tmp/fake-home/.config/screenshotsticky/sst-star-shown")

        let xdgPath = StarInterstitial.flagFileURL(
            environment: ["XDG_CONFIG_HOME": "/tmp/custom-xdg"],
            homeDirectory: fakeHome
        )
        XCTAssertEqual(xdgPath.path, "/tmp/custom-xdg/screenshotsticky/sst-star-shown")

        let sstHomePath = StarInterstitial.flagFileURL(
            environment: ["SST_HOME": "/tmp/custom-sst", "XDG_CONFIG_HOME": "/tmp/custom-xdg"],
            homeDirectory: fakeHome
        )
        XCTAssertEqual(sstHomePath.path, "/tmp/custom-sst/sst-star-shown")
    }

    func testRenderBoxHasConsistentBorderWidths() {
        let box = StarInterstitial.renderBox(terminalWidth: 80)
        let boxLines = box.split(separator: "\n").filter { $0.contains("┌") || $0.contains("│") || $0.contains("└") }
        XCTAssertGreaterThanOrEqual(boxLines.count, 8)
        let widths = Set(boxLines.map(\.count))
        XCTAssertEqual(widths.count, 1, "all box lines must share identical column width; got \(widths)")
    }
}
