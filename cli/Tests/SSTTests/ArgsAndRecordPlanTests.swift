import Foundation
import ScreenshotStickyCore
import SSTCore
import XCTest

final class ArgsAndRecordPlanTests: XCTestCase {
    private let sampleDevices: [(uid: String, name: String)] = [
        (uid: "built-in-mic", name: "MacBook Pro Microphone"),
        (uid: "usb-scarlett", name: "Scarlett 2i2 USB"),
        (uid: "blackhole-2ch", name: "BlackHole 2ch"),
    ]
    private var defaultDevice: (uid: String, name: String) { sampleDevices[0] }

    func testVersionMatchesApp() {
        XCTAssertEqual(sstVersion, "1.5.0")
    }

    func testArgsQuietAndJSONAndOutputVariants() throws {
        let a1 = try Args(["--json", "-q", "-o", "/tmp/a.png"])
        XCTAssertTrue(a1.has("json"))
        XCTAssertTrue(a1.has("quiet"))
        XCTAssertEqual(a1.opt("output"), "/tmp/a.png")

        let a2 = try Args(["--quiet", "--output=/tmp/b.mp4"])
        XCTAssertTrue(a2.has("quiet"))
        XCTAssertEqual(a2.opt("output"), "/tmp/b.mp4")

        let a3 = try Args(["-o=/tmp/c.m4a"])
        XCTAssertEqual(a3.opt("output"), "/tmp/c.m4a")
    }

    func testArgsMicBareAndNamedAndOverrides() throws {
        // Bare --mic followed by another flag keeps default mic.
        let bare = try Args(["--mic", "-o", "/tmp/demo.mp4", "--json"])
        XCTAssertTrue(bare.has("mic"))
        XCTAssertNil(bare.opt("mic"))
        XCTAssertEqual(bare.opt("output"), "/tmp/demo.mp4")

        // --mic with explicit device name.
        let named = try Args(["--mic", "Scarlett 2i2 USB", "-o", "/tmp/demo.mp4"])
        XCTAssertTrue(named.has("mic"))
        XCTAssertEqual(named.opt("mic"), "Scarlett 2i2 USB")

        // --mic=value syntax.
        let eq = try Args(["--mic=usb-scarlett"])
        XCTAssertTrue(eq.has("mic"))
        XCTAssertEqual(eq.opt("mic"), "usb-scarlett")

        // --no-mic overrides earlier --mic.
        let disabled = try Args(["--mic", "Scarlett 2i2 USB", "--no-mic"])
        XCTAssertFalse(disabled.has("mic"))
        XCTAssertTrue(disabled.has("no-mic"))
        XCTAssertNil(disabled.opt("mic"))

        // Leading subcommand `start` is not swallowed by --mic.
        let sub = try Args(["--mic", "start", "-o", "/tmp/rec.mp4"])
        XCTAssertTrue(sub.has("mic"))
        XCTAssertNil(sub.opt("mic"))
        XCTAssertEqual(sub.positionals, ["start"])
    }

    func testArgsRepeatableInputsAndSystemAudioToggle() throws {
        let args = try Args([
            "--system-audio",
            "--mic",
            "--input", "Scarlett 2i2 USB",
            "--input=BlackHole 2ch",
        ])
        XCTAssertTrue(args.has("system-audio"))
        XCTAssertTrue(args.has("mic"))
        XCTAssertEqual(args.opts("input"), ["Scarlett 2i2 USB", "BlackHole 2ch"])

        let toggledOff = try Args(["--system-audio", "--no-system-audio"])
        XCTAssertFalse(toggledOff.has("system-audio"))
        XCTAssertTrue(toggledOff.has("no-system-audio"))
    }

    func testRecordingPlanNamedTracksMatchApp() throws {
        let args = try Args([
            "--system-audio",
            "--mic",
            "--input", "Scarlett 2i2",
            "--input", "blackhole-2ch",
        ])
        let plan = try RecordingPlanResolver.resolve(
            args: args,
            defaultInput: defaultDevice,
            availableDevices: sampleDevices
        )

        XCTAssertTrue(plan.screen)
        XCTAssertTrue(plan.wantsSystemAudio)
        XCTAssertTrue(plan.wantsMic)
        XCTAssertFalse(plan.isAudioOnly)
        XCTAssertTrue(plan.needsSCStream)
        XCTAssertTrue(plan.needsMicPermission)
        XCTAssertEqual(plan.audioTracks.map(\.id), [
            .systemAudio,
            .microphone,
            .device("usb-scarlett"),
            .device("blackhole-2ch"),
        ])
        XCTAssertEqual(plan.audioTracks.map(\.title), [
            "System Audio",
            "Microphone (MacBook Pro Microphone)",
            "Input: Scarlett 2i2 USB",
            "Input: BlackHole 2ch",
        ])
    }

    func testRecordingPlanAudioOnlyWithoutSystemAudioDoesNotNeedSCStream() throws {
        let args = try Args(["--no-screen", "--mic", "Scarlett"])
        let plan = try RecordingPlanResolver.resolve(
            args: args,
            defaultInput: defaultDevice,
            availableDevices: sampleDevices
        )

        XCTAssertFalse(plan.screen)
        XCTAssertTrue(plan.isAudioOnly)
        XCTAssertFalse(plan.needsSCStream)
        XCTAssertTrue(plan.needsMicPermission)
        XCTAssertEqual(plan.audioTracks, [
            ResolvedAudioTrack(
                id: .microphone,
                title: "Microphone (Scarlett 2i2 USB)",
                deviceUID: "usb-scarlett"
            ),
        ])

        let defaultURL = RecordingPlanResolver.defaultOutputURL(
            isAudioOnly: plan.isAudioOnly,
            directory: URL(fileURLWithPath: "/tmp"),
            ts: "20261204-031500"
        )
        XCTAssertEqual(defaultURL.pathExtension, "m4a")
        XCTAssertEqual(RecordingPlanResolver.fileType(for: defaultURL, isAudioOnly: true), .m4a)
    }

    func testRecordingPlanAudioOnlyWithSystemAudioNeedsSCStream() throws {
        let args = try Args(["--no-screen", "--system-audio"])
        let plan = try RecordingPlanResolver.resolve(
            args: args,
            defaultInput: defaultDevice,
            availableDevices: sampleDevices
        )
        XCTAssertFalse(plan.screen)
        XCTAssertTrue(plan.isAudioOnly)
        XCTAssertTrue(plan.needsSCStream)
        XCTAssertFalse(plan.needsMicPermission)
        XCTAssertEqual(plan.audioTracks.map(\.title), ["System Audio"])
    }

    func testRecordingPlanNoScreenWithNoAudioThrowsUsageError() throws {
        let args = try Args(["--no-screen"])
        XCTAssertThrowsError(
            try RecordingPlanResolver.resolve(args: args, defaultInput: defaultDevice, availableDevices: sampleDevices)
        ) { err in
            guard let sstErr = err as? SSTError else { return XCTFail("expected SSTError, got \(err)") }
            XCTAssertEqual(sstErr.code, .usage)
        }
    }

    func testRecordingPlanUnknownInputThrowsNoDeviceError() throws {
        let args = try Args(["--input", "NonExistentInterface9000"])
        XCTAssertThrowsError(
            try RecordingPlanResolver.resolve(args: args, defaultInput: defaultDevice, availableDevices: sampleDevices)
        ) { err in
            guard let sstErr = err as? SSTError else { return XCTFail("expected SSTError, got \(err)") }
            XCTAssertEqual(sstErr.code, .noDevice)
        }
    }

    func testRecordingPlanDeduplicatesInputMatchingMic() throws {
        let args = try Args(["--mic", "--input", "MacBook Pro Microphone"])
        let plan = try RecordingPlanResolver.resolve(
            args: args,
            defaultInput: defaultDevice,
            availableDevices: sampleDevices
        )
        XCTAssertEqual(plan.audioTracks.count, 1)
        XCTAssertEqual(plan.audioTracks[0].id, .microphone)
    }

    func testStripRecordStartArgsSafelyRemovesFlags() {
        let raw = ["start", "--mic", "Scarlett", "--session", "s1", "-o", "/tmp/a.mp4", "--json", "--input", "BlackHole"]
        XCTAssertEqual(
            RecordingPlanResolver.stripRecordStartArgs(raw),
            ["--mic", "Scarlett", "--input", "BlackHole"]
        )
    }

    func testHelpTextCoversRequiredSectionsAndCommands() {
        let main = HelpText.main
        for needle in [
            "USAGE:",
            "screenshot",
            "capture",
            "record",
            "list",
            "doctor",
            "version",
            "--json",
            "--quiet",
            "--agent",
            "--output",
            "EXIT CODES:",
            "ENVIRONMENT VARIABLES:",
            "EXAMPLES:",
            "SST_API_KEY",
            "SST_NO_STAR",
        ] {
            XCTAssertTrue(main.contains(needle), "main help missing '\(needle)'")
        }

        XCTAssertNotNil(HelpText.forCommand("screenshot"))
        XCTAssertNotNil(HelpText.forCommand("capture"))
        XCTAssertNotNil(HelpText.forCommand("record"))
        XCTAssertNotNil(HelpText.forCommand("list"))
        XCTAssertTrue(HelpText.forCommand("record")!.contains("--no-screen"))
        XCTAssertTrue(HelpText.forCommand("record")!.contains("--input"))
        XCTAssertTrue(HelpText.forCommand("list")!.contains("sources"))
    }
}
