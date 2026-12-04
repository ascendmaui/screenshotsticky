import AVFoundation
import CoreMedia
import CoreVideo
import XCTest
@testable import ScreenshotStickyCore

final class RecordingSourcesModelTests: XCTestCase {
    private var suiteName: String!
    private var testDefaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.screenshotsticky.tests.recordingsources.\(UUID().uuidString)"
        testDefaults = UserDefaults(suiteName: suiteName)!
        testDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        if let suiteName {
            testDefaults?.removePersistentDomain(forName: suiteName)
        }
        testDefaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testSourceIDRawValuesAndCodable() throws {
        let ids: [RecordingSourceID] = [
            .screen,
            .systemAudio,
            .microphone,
            .device("AppleUSBAudioEngine:Focusrite:Scarlett:123")
        ]
        XCTAssertEqual(RecordingSourceID.screen.rawValue, "screen")
        XCTAssertEqual(RecordingSourceID.systemAudio.rawValue, "audio.system")
        XCTAssertEqual(RecordingSourceID.microphone.rawValue, "audio.mic")
        XCTAssertEqual(RecordingSourceID.device("abc").rawValue, "audio.device:abc")
        XCTAssertNil(RecordingSourceID(rawValue: "audio.device:"))
        XCTAssertNil(RecordingSourceID(rawValue: "unknown"))

        let data = try JSONEncoder().encode(ids)
        let decoded = try JSONDecoder().decode([RecordingSourceID].self, from: data)
        XCTAssertEqual(decoded, ids)
    }

    func testDefaultSelectionPreservesLegacyBehavior() {
        let sel = RecordingSourceSelection.default
        XCTAssertTrue(sel.screenEnabled)
        XCTAssertTrue(sel.isEnabled(.screen))
        XCTAssertTrue(sel.isEnabled(.systemAudio))
        XCTAssertFalse(sel.isEnabled(.microphone))
        XCTAssertFalse(sel.isEnabled(.device("usb-1")))
        XCTAssertEqual(sel.enabledIDs, [.systemAudio])
    }

    func testTogglingSources() {
        var sel = RecordingSourceSelection.default
        sel.setEnabled(false, for: .screen)
        XCTAssertFalse(sel.screenEnabled)
        XCTAssertFalse(sel.isEnabled(.screen))

        sel.setEnabled(false, for: .systemAudio)
        XCTAssertFalse(sel.isEnabled(.systemAudio))

        sel.setEnabled(true, for: .microphone)
        sel.setEnabled(true, for: .device("uid-usb"))
        XCTAssertTrue(sel.isEnabled(.microphone))
        XCTAssertTrue(sel.isEnabled(.device("uid-usb")))

        sel.setEnabled(false, for: .device("uid-usb"))
        XCTAssertFalse(sel.isEnabled(.device("uid-usb")))
        XCTAssertEqual(sel.enabledIDs, [.microphone])
    }

    func testPersistenceRoundTrip() {
        let store = RecordingSourceStore(defaults: testDefaults)
        // Fresh store returns default
        XCTAssertEqual(store.load(), .default)

        var custom = RecordingSourceSelection.default
        custom.setEnabled(false, for: .systemAudio)
        custom.setEnabled(true, for: .microphone)
        custom.setEnabled(true, for: .device("usb-mic-99"))
        store.save(custom)

        let reloaded = store.load()
        XCTAssertEqual(reloaded, custom)
        XCTAssertNotNil(testDefaults.data(forKey: RecordingSourceStore.storageKey))
    }

    func testPlanOrderingDroppingUnavailableAndDedupDefaultInput() {
        var sel = RecordingSourceSelection.default
        sel.setEnabled(true, for: .systemAudio)
        sel.setEnabled(true, for: .microphone)
        sel.setEnabled(true, for: .device("uid-zeta"))
        sel.setEnabled(true, for: .device("uid-alpha"))
        sel.setEnabled(true, for: .device("uid-default"))   // duplicate of default input
        sel.setEnabled(true, for: .device("uid-unplugged")) // not currently connected

        // Deliberately pass unsorted + duplicate default input to verify ordering & dedup
        let available: [AudioSourceDescriptor] = [
            AudioSourceDescriptor(id: .device("uid-zeta"), displayName: "Zeta Interface", kind: .device, isDefaultInput: false),
            AudioSourceDescriptor(id: .device("uid-default"), displayName: "Built-in Mic", kind: .device, isDefaultInput: true, deviceUID: "uid-default"),
            AudioSourceDescriptor(id: .microphone, displayName: "Built-in Mic", kind: .microphone, isDefaultInput: true, deviceUID: "uid-default"),
            AudioSourceDescriptor(id: .device("uid-alpha"), displayName: "Alpha USB Mic", kind: .device, isDefaultInput: false),
            AudioSourceDescriptor(id: .systemAudio, displayName: "System Audio", kind: .systemAudio, isDefaultInput: false)
        ]

        let plan = sel.plan(available: available)
        XCTAssertTrue(plan.screen)
        XCTAssertFalse(plan.isVideoOnly)
        XCTAssertFalse(plan.isAudioOnly)
        XCTAssertFalse(plan.isEmpty)

        XCTAssertEqual(
            plan.audioTracks,
            [
                AudioTrackPlan(id: .systemAudio, title: "System Audio"),
                AudioTrackPlan(id: .microphone, title: "Microphone (Built-in Mic)"),
                AudioTrackPlan(id: .device("uid-alpha"), title: "Input: Alpha USB Mic"),
                AudioTrackPlan(id: .device("uid-zeta"), title: "Input: Zeta Interface")
            ]
        )

        // Unavailable device must still be remembered in selection
        XCTAssertTrue(sel.isEnabled(.device("uid-unplugged")))
    }

    func testBuildCatalogExcludesDefaultInputFromOtherDevices() {
        let catalog = AudioSourceDescriptor.buildCatalog(
            includeSystemAudio: true,
            defaultInput: (uid: "builtin-1", name: "MacBook Pro Microphone"),
            devices: [
                (uid: "usb-b", name: "Zoom H6"),
                (uid: "builtin-1", name: "MacBook Pro Microphone"),
                (uid: "usb-a", name: "Blue Yeti")
            ]
        )

        XCTAssertEqual(catalog.map(\.id), [.systemAudio, .microphone, .device("usb-a"), .device("usb-b")])
        XCTAssertEqual(catalog.filter { $0.deviceUID == "builtin-1" }.count, 1)
    }

    func testPlanFlagsVideoOnlyAudioOnlyAndEmpty() {
        let available: [AudioSourceDescriptor] = [
            AudioSourceDescriptor(id: .systemAudio, displayName: "System Audio", kind: .systemAudio),
            AudioSourceDescriptor(id: .microphone, displayName: "Studio Mic", kind: .microphone, isDefaultInput: true)
        ]

        // Video only
        let videoOnlySel = RecordingSourceSelection(screenEnabled: true, enabledIDs: [])
        let videoOnly = videoOnlySel.plan(available: available)
        XCTAssertTrue(videoOnly.isVideoOnly)
        XCTAssertFalse(videoOnly.isAudioOnly)
        XCTAssertFalse(videoOnly.isEmpty)
        XCTAssertEqual(videoOnly.statusCaption, "Video only — no audio")

        // Audio only
        let audioOnlySel = RecordingSourceSelection(screenEnabled: false, enabledIDs: [.microphone])
        let audioOnly = audioOnlySel.plan(available: available)
        XCTAssertFalse(audioOnly.isVideoOnly)
        XCTAssertTrue(audioOnly.isAudioOnly)
        XCTAssertFalse(audioOnly.isEmpty)
        XCTAssertEqual(audioOnly.statusCaption, "Audio only")

        // Empty (nothing selected)
        let emptySel = RecordingSourceSelection(screenEnabled: false, enabledIDs: [])
        let empty = emptySel.plan(available: available)
        XCTAssertFalse(empty.isVideoOnly)
        XCTAssertFalse(empty.isAudioOnly)
        XCTAssertTrue(empty.isEmpty)
        XCTAssertEqual(empty.statusCaption, "Nothing selected — enable at least one source")

        // Empty when only unavailable source is enabled and screen is off
        let unavailableOnly = RecordingSourceSelection(screenEnabled: false, enabledIDs: [.device("missing")])
        XCTAssertTrue(unavailableOnly.plan(available: available).isEmpty)

        // Screen + 2 audio tracks caption
        let multiSel = RecordingSourceSelection(screenEnabled: true, enabledIDs: [.systemAudio, .microphone])
        XCTAssertEqual(multiSel.plan(available: available).statusCaption, "Screen + 2 audio tracks")
    }
}

final class MultiTrackRecordingWriterTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = URL(fileURLWithPath: "/tmp")
            .appendingPathComponent("ss-multitrack-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        tempDir = nil
        try super.tearDownWithError()
    }

    // (a) video + 3 audio tracks => 1 video track, 3 audio tracks, titles equal expected strings
    func testVideoPlusThreeNamedAudioTracks() async throws {
        let outURL = tempDir.appendingPathComponent("video_plus_3_audio.mp4")
        let tracks: [AudioTrackConfig] = [
            AudioTrackConfig(id: .systemAudio, title: "System Audio", sampleRate: 48_000, channels: 2),
            AudioTrackConfig(id: .microphone, title: "Microphone (Studio Mic)", sampleRate: 48_000, channels: 1),
            AudioTrackConfig(id: .device("usb-1"), title: "Input: Scarlett 2i2", sampleRate: 48_000, channels: 1)
        ]

        let writer = try MultiTrackRecordingWriter(
            url: outURL,
            fileType: .mp4,
            video: VideoTrackConfig(width: 128, height: 128, frameRate: 30),
            audioTracks: tracks
        )

        let baseSec = 100.0

        // Send a pre-video audio sample to verify session waits for first video frame.
        let earlyAudio = try makeSineAudioSampleBuffer(
            sampleRate: 48_000,
            channels: 2,
            frameCount: 1024,
            frequency: 440,
            pts: CMTime(seconds: baseSec - 0.1, preferredTimescale: 48_000)
        )
        XCTAssertFalse(writer.appendAudio(trackID: .systemAudio, sampleBuffer: earlyAudio))

        // Write 18 video frames (0.6s @ 30fps)
        for i in 0..<18 {
            let pb = try makeSolidPixelBuffer(width: 128, height: 128, frameIndex: i)
            let pts = CMTime(seconds: baseSec + Double(i) / 30.0, preferredTimescale: 600)
            let appended = await appendVideoWaiting(writer, pixelBuffer: pb, hostTime: pts)
            XCTAssertTrue(appended, "frame \(i) should append")
        }

        // Write ~0.6s of sine-wave audio on all 3 tracks (28 buffers of 1024 samples @ 48kHz)
        for i in 0..<28 {
            let pts = CMTime(
                value: Int64(baseSec * 48_000) + Int64(i * 1024),
                timescale: 48_000
            )
            let sysBuf = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 2, frameCount: 1024, frequency: 440, pts: pts)
            let micBuf = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 1, frameCount: 1024, frequency: 660, pts: pts)
            let devBuf = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 1, frameCount: 1024, frequency: 880, pts: pts)

            let sysOK = await appendAudioWaiting(writer, trackID: .systemAudio, sampleBuffer: sysBuf)
            let micOK = await appendAudioWaiting(writer, trackID: .microphone, sampleBuffer: micBuf)
            let devOK = await appendAudioWaiting(writer, trackID: .device("usb-1"), sampleBuffer: devBuf)
            XCTAssertTrue(sysOK)
            XCTAssertTrue(micOK)
            XCTAssertTrue(devOK)
        }

        let summary = await writer.finish()
        XCTAssertNil(summary.writerError)
        XCTAssertEqual(summary.videoFrames, 18)
        XCTAssertEqual(summary.audioSamplesByTrack[.systemAudio], 28)
        XCTAssertEqual(summary.audioSamplesByTrack[.microphone], 28)
        XCTAssertEqual(summary.audioSamplesByTrack[.device("usb-1")], 28)
        XCTAssertTrue(summary.droppedAudioTracks.isEmpty)

        // Reopen with AVURLAsset and verify track counts + readable track titles
        let asset = AVURLAsset(url: outURL)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)

        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 3)

        let expectedTitles = [
            "System Audio",
            "Microphone (Studio Mic)",
            "Input: Scarlett 2i2"
        ]

        var readTitles: [String] = []
        for track in audioTracks {
            let title = await MultiTrackRecordingWriter.readTrackTitle(from: track)
            readTitles.append(title ?? "")
        }
        XCTAssertEqual(readTitles, expectedTitles)

        // ffprobe cross-check (independent demuxer): same number of audio streams, all AAC.
        // (ffprobe shows hdlr names, not the QuickTime track-name metadata AVFoundation reads.)
        if let ffprobeCodecs = ffprobeAudioHandlerNames(for: outURL) {
            XCTAssertEqual(ffprobeCodecs, Array(repeating: "aac", count: expectedTitles.count))
        }

        let duration = try await asset.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0.3)
    }

    // (b) no audio => exactly 1 video track, 0 audio tracks
    func testVideoOnlyNoAudio() async throws {
        let outURL = tempDir.appendingPathComponent("video_only.mp4")
        let writer = try MultiTrackRecordingWriter(
            url: outURL,
            fileType: .mp4,
            video: VideoTrackConfig(width: 128, height: 128, frameRate: 30),
            audioTracks: []
        )

        let baseSec = 25.0
        for i in 0..<12 {
            let pb = try makeSolidPixelBuffer(width: 128, height: 128, frameIndex: i)
            let pts = CMTime(seconds: baseSec + Double(i) / 30.0, preferredTimescale: 600)
            let appended = await appendVideoWaiting(writer, pixelBuffer: pb, hostTime: pts)
            XCTAssertTrue(appended, "frame \(i) should append")
        }

        let summary = await writer.finish()
        XCTAssertNil(summary.writerError)
        XCTAssertEqual(summary.videoFrames, 12)
        XCTAssertEqual(summary.totalAudioSamples, 0)

        let asset = AVURLAsset(url: outURL)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertEqual(audioTracks.count, 0)
    }

    // (e) channel-count mismatch (e.g. ScreenCaptureKit mic delivering stereo into a mono track,
    // or a mono device feeding a stereo track) must not drop the track or fail the file.
    func testChannelCountMismatchIsConvertedNotDropped() async throws {
        let outURL = tempDir.appendingPathComponent("mismatch.mp4")
        let writer = try MultiTrackRecordingWriter(
            url: outURL,
            fileType: .mp4,
            video: VideoTrackConfig(width: 128, height: 128, frameRate: 30),
            audioTracks: [
                AudioTrackConfig(id: .microphone, title: "Microphone (Mono Track)", sampleRate: 48_000, channels: 1),
                AudioTrackConfig(id: .device("usb-2"), title: "Input: Stereo Track", sampleRate: 48_000, channels: 2)
            ]
        )
        let baseSec = 50.0
        for i in 0..<12 {
            let pb = try makeSolidPixelBuffer(width: 128, height: 128, frameIndex: i)
            let appended = await appendVideoWaiting(writer, pixelBuffer: pb, hostTime: CMTime(seconds: baseSec + Double(i) / 30.0, preferredTimescale: 600))
            XCTAssertTrue(appended)
        }
        for i in 0..<16 {
            let pts = CMTime(value: Int64(baseSec * 48_000) + Int64(i * 1024), timescale: 48_000)
            let stereoIntoMono = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 2, frameCount: 1024, frequency: 500, pts: pts)
            let monoIntoStereo = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 1, frameCount: 1024, frequency: 700, pts: pts)
            _ = await appendAudioWaiting(writer, trackID: .microphone, sampleBuffer: stereoIntoMono)
            _ = await appendAudioWaiting(writer, trackID: .device("usb-2"), sampleBuffer: monoIntoStereo)
        }
        let summary = await writer.finish()
        XCTAssertNil(summary.writerError)
        XCTAssertTrue(summary.droppedAudioTracks.isEmpty, "dropped: \(summary.droppedAudioTracks)")
        XCTAssertGreaterThan(summary.audioSamplesByTrack[.microphone] ?? 0, 8)
        XCTAssertGreaterThan(summary.audioSamplesByTrack[.device("usb-2")] ?? 0, 8)
        let asset = AVURLAsset(url: outURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(audioTracks.count, 2)
    }

    // (c) audio-only => 0 video tracks, N audio tracks (.m4a)
    func testAudioOnlyMultipleTracks() async throws {
        let outURL = tempDir.appendingPathComponent("audio_only.m4a")
        let tracks: [AudioTrackConfig] = [
            AudioTrackConfig(id: .microphone, title: "Microphone (Built-in)", sampleRate: 48_000, channels: 1),
            AudioTrackConfig(id: .device("usb-2"), title: "Input: Blue Yeti", sampleRate: 48_000, channels: 1)
        ]

        let writer = try MultiTrackRecordingWriter(
            url: outURL,
            fileType: .m4a,
            video: nil,
            audioTracks: tracks
        )

        let baseSec = 50.0
        for i in 0..<24 {
            let pts = CMTime(
                value: Int64(baseSec * 48_000) + Int64(i * 1024),
                timescale: 48_000
            )
            let micBuf = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 1, frameCount: 1024, frequency: 440, pts: pts)
            let usbBuf = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 1, frameCount: 1024, frequency: 554, pts: pts)
            let micOK = await appendAudioWaiting(writer, trackID: .microphone, sampleBuffer: micBuf)
            let usbOK = await appendAudioWaiting(writer, trackID: .device("usb-2"), sampleBuffer: usbBuf)
            XCTAssertTrue(micOK)
            XCTAssertTrue(usbOK)
        }

        let summary = await writer.finish()
        XCTAssertNil(summary.writerError)
        XCTAssertEqual(summary.videoFrames, 0)
        XCTAssertEqual(summary.audioSamplesByTrack[.microphone], 24)
        XCTAssertEqual(summary.audioSamplesByTrack[.device("usb-2")], 24)

        let asset = AVURLAsset(url: outURL)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 0)
        XCTAssertEqual(audioTracks.count, 2)

        let expectedTitles = ["Microphone (Built-in)", "Input: Blue Yeti"]
        var readTitles: [String] = []
        for track in audioTracks {
            let title = await MultiTrackRecordingWriter.readTrackTitle(from: track)
            readTitles.append(title ?? "")
        }
        XCTAssertEqual(readTitles, expectedTitles)

        // ffprobe cross-check (independent demuxer): same number of audio streams, all AAC.
        // (ffprobe shows hdlr names, not the QuickTime track-name metadata AVFoundation reads.)
        if let ffprobeCodecs = ffprobeAudioHandlerNames(for: outURL) {
            XCTAssertEqual(ffprobeCodecs, Array(repeating: "aac", count: expectedTitles.count))
        }
    }

    // (d) one track failing or absent does not break video or remaining audio tracks
    func testOneFailingAndOneAbsentTrackDoNotBreakOthers() async throws {
        let outURL = tempDir.appendingPathComponent("resilient_tracks.mp4")
        let failingID = RecordingSourceID.device("flaky-usb")
        let absentID = RecordingSourceID.device("silent-usb")
        let tracks: [AudioTrackConfig] = [
            AudioTrackConfig(id: .systemAudio, title: "System Audio", sampleRate: 48_000, channels: 2),
            AudioTrackConfig(id: failingID, title: "Input: Flaky Mic", sampleRate: 48_000, channels: 1),
            AudioTrackConfig(id: absentID, title: "Input: Silent Mic", sampleRate: 48_000, channels: 1)
        ]

        let writer = try MultiTrackRecordingWriter(
            url: outURL,
            fileType: .mp4,
            video: VideoTrackConfig(width: 128, height: 128, frameRate: 30),
            audioTracks: tracks,
            maxConsecutiveAudioFailures: 4
        )

        let baseSec = 10.0
        for i in 0..<15 {
            let pb = try makeSolidPixelBuffer(width: 128, height: 128, frameIndex: i)
            let pts = CMTime(seconds: baseSec + Double(i) / 30.0, preferredTimescale: 600)
            let appended = await appendVideoWaiting(writer, pixelBuffer: pb, hostTime: pts)
            XCTAssertTrue(appended, "frame \(i) should append")
        }

        // Send a wrong-media-type (video) sample buffer repeatedly to `failingID` to force it to drop.
        let bogusVideoSample = try makeVideoSampleBuffer(
            pixelBuffer: makeSolidPixelBuffer(width: 128, height: 128, frameIndex: 0),
            pts: CMTime(seconds: baseSec + 0.05, preferredTimescale: 600)
        )
        for _ in 0..<6 {
            XCTAssertFalse(writer.appendAudio(trackID: failingID, sampleBuffer: bogusVideoSample))
        }

        // Meanwhile, feed valid audio samples to `.systemAudio` (and zero samples to `absentID`).
        for i in 0..<20 {
            let pts = CMTime(
                value: Int64(baseSec * 48_000) + Int64(i * 1024),
                timescale: 48_000
            )
            let sysBuf = try makeSineAudioSampleBuffer(sampleRate: 48_000, channels: 2, frameCount: 1024, frequency: 440, pts: pts)
            let sysOK = await appendAudioWaiting(writer, trackID: .systemAudio, sampleBuffer: sysBuf)
            XCTAssertTrue(sysOK)
        }

        let summary = await writer.finish()
        XCTAssertNil(summary.writerError)
        XCTAssertEqual(summary.videoFrames, 15)
        XCTAssertEqual(summary.audioSamplesByTrack[.systemAudio], 20)
        XCTAssertEqual(summary.audioSamplesByTrack[failingID], 0)
        XCTAssertEqual(summary.audioSamplesByTrack[absentID], 0)
        XCTAssertTrue(summary.droppedAudioTracks.contains(failingID))
        XCTAssertFalse(summary.droppedAudioTracks.contains(.systemAudio))

        let asset = AVURLAsset(url: outURL)
        let isPlayable = try await asset.load(.isPlayable)
        XCTAssertTrue(isPlayable)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(videoTracks.count, 1)
        XCTAssertGreaterThanOrEqual(audioTracks.count, 1)
        let firstAudioTitle = await MultiTrackRecordingWriter.readTrackTitle(from: audioTracks[0])
        XCTAssertEqual(firstAudioTitle, "System Audio")
    }

    func testWriterRejectsEmptyConfiguration() {
        let outURL = tempDir.appendingPathComponent("empty.mp4")
        XCTAssertThrowsError(
            try MultiTrackRecordingWriter(url: outURL, fileType: .mp4, video: nil, audioTracks: [])
        )
    }

    // MARK: - Synthetic Buffer & Readiness Helpers

    private func appendVideoWaiting(
        _ writer: MultiTrackRecordingWriter,
        pixelBuffer: CVPixelBuffer,
        hostTime: CMTime
    ) async -> Bool {
        for _ in 0..<40 {
            if writer.appendVideo(pixelBuffer, hostTime: hostTime) {
                return true
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return false
    }

    private func appendAudioWaiting(
        _ writer: MultiTrackRecordingWriter,
        trackID: RecordingSourceID,
        sampleBuffer: CMSampleBuffer
    ) async -> Bool {
        for _ in 0..<40 {
            if writer.appendAudio(trackID: trackID, sampleBuffer: sampleBuffer) {
                return true
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return false
    }

    private func ffprobeAudioHandlerNames(for url: URL) -> [String]? {
        let candidates = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe", "/usr/bin/ffprobe"]
        guard let bin = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            return nil
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: bin)
        process.arguments = [
            "-v", "error",
            "-select_streams", "a",
            "-show_entries", "stream=codec_name",
            "-of", "default=noprint_wrappers=1:nokey=1",
            url.path
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            return nil
        }
        guard process.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8) else { return nil }
        return out
            .split(whereSeparator: \.isNewline)
            .map { String($0) }
    }

    private func makeSolidPixelBuffer(width: Int, height: Int, frameIndex: Int) throws -> CVPixelBuffer {
        var pixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            nil,
            &pixelBuffer
        )
        guard status == kCVReturnSuccess, let pb = pixelBuffer else {
            throw NSError(domain: "TestError", code: Int(status))
        }

        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }

        if let base = CVPixelBufferGetBaseAddress(pb) {
            let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            let b = UInt8((frameIndex * 13) % 255)
            let g = UInt8((frameIndex * 29 + 60) % 255)
            let r = UInt8((frameIndex * 47 + 120) % 255)
            for y in 0..<height {
                let row = ptr.advanced(by: y * bytesPerRow)
                for x in 0..<width {
                    let off = x * 4
                    row[off] = b
                    row[off + 1] = g
                    row[off + 2] = r
                    row[off + 3] = 255
                }
            }
        }
        return pb
    }

    private func makeSineAudioSampleBuffer(
        sampleRate: Double,
        channels: Int,
        frameCount: Int,
        frequency: Double,
        pts: CMTime
    ) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Float32>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Float32>.size),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )

        var formatDesc: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc else {
            throw NSError(domain: "TestAudioFmt", code: Int(fmtStatus))
        }

        var samples = [Float32](repeating: 0, count: frameCount * channels)
        let twoPi = 2.0 * Double.pi
        for f in 0..<frameCount {
            let value = Float32(0.25 * sin(twoPi * frequency * Double(f) / sampleRate))
            for ch in 0..<channels {
                samples[f * channels + ch] = value
            }
        }

        let byteCount = samples.count * MemoryLayout<Float32>.size
        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard blockStatus == kCMBlockBufferNoErr, let blockBuffer else {
            throw NSError(domain: "TestBlockBuf", code: Int(blockStatus))
        }

        let copyStatus = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(
                with: raw.baseAddress!,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard copyStatus == kCMBlockBufferNoErr else {
            throw NSError(domain: "TestBlockCopy", code: Int(copyStatus))
        }

        var sampleBuffer: CMSampleBuffer?
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sampleBuffer else {
            throw NSError(domain: "TestSampleBuf", code: Int(sbStatus))
        }
        return sampleBuffer
    }

    private func makeVideoSampleBuffer(pixelBuffer: CVPixelBuffer, pts: CMTime) throws -> CMSampleBuffer {
        var fmt: CMVideoFormatDescription?
        let fmtStatus = CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &fmt
        )
        guard fmtStatus == noErr, let fmt else {
            throw NSError(domain: "TestVidFmt", code: Int(fmtStatus))
        }

        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: pts,
            decodeTimeStamp: .invalid
        )
        var sb: CMSampleBuffer?
        let status = CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescription: fmt,
            sampleTiming: &timing,
            sampleBufferOut: &sb
        )
        guard status == noErr, let sb else {
            throw NSError(domain: "TestVidSB", code: Int(status))
        }
        return sb
    }
}
