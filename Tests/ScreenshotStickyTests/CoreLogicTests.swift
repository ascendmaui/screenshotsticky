import XCTest
import AppKit
@testable import ScreenshotStickyCore

final class RegionGeometryTests: XCTestCase {
    func testNormalizeInvertsDrag() {
        let raw = CGRect(x: 100, y: 100, width: -40, height: -30)
        let n = RegionGeometry.normalizeSelection(raw)
        XCTAssertNotNil(n)
        XCTAssertEqual(n!.width, 40, accuracy: 0.001)
        XCTAssertEqual(n!.height, 30, accuracy: 0.001)
        XCTAssertEqual(n!.minX, 60, accuracy: 0.001)
        XCTAssertEqual(n!.minY, 70, accuracy: 0.001)
    }

    func testNormalizeRejectsTiny() {
        XCTAssertNil(RegionGeometry.normalizeSelection(CGRect(x: 0, y: 0, width: 4, height: 100)))
        XCTAssertNil(RegionGeometry.normalizeSelection(CGRect(x: 0, y: 0, width: 100, height: 2)))
    }

    func testNormalizeAcceptsMinimum() {
        let n = RegionGeometry.normalizeSelection(CGRect(x: 10, y: 10, width: 8, height: 8))
        XCTAssertNotNil(n)
        XCTAssertEqual(n!.width, 8, accuracy: 0.001)
    }

    func testClampKeepsInsideBounds() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let r = RegionGeometry.clamp(CGRect(x: -20, y: 90, width: 40, height: 40), to: bounds)
        XCTAssertGreaterThanOrEqual(r.minX, bounds.minX)
        XCTAssertGreaterThanOrEqual(r.minY, bounds.minY)
        XCTAssertLessThanOrEqual(r.maxX, bounds.maxX)
        XCTAssertLessThanOrEqual(r.maxY, bounds.maxY)
    }
}

final class StickyChromeLogicTests: XCTestCase {
    func testMinimizeExpandToggle() {
        var chrome = StickyChromeLogic()
        XCTAssertFalse(chrome.isMinimized)
        chrome.minimize()
        XCTAssertTrue(chrome.isMinimized)
        chrome.expand()
        XCTAssertFalse(chrome.isMinimized)
        chrome.toggle()
        XCTAssertTrue(chrome.isMinimized)
        chrome.toggle()
        XCTAssertFalse(chrome.isMinimized)
    }

    func testPanelSizeMinimized() {
        let chrome = StickyChromeLogic(isMinimized: true)
        let s = chrome.panelSize(tileWidth: 180, itemCount: 3, maxVisibleTiles: 5, screenHeight: 900)
        XCTAssertEqual(s.width, 168, accuracy: 0.1)
        XCTAssertEqual(s.height, 48, accuracy: 0.1)
    }

    func testPanelSizeExpandedGrowsWithTiles() {
        let chrome = StickyChromeLogic(isMinimized: false)
        let empty = chrome.panelSize(tileWidth: 180, itemCount: 0, maxVisibleTiles: 5, screenHeight: 900)
        let filled = chrome.panelSize(tileWidth: 180, itemCount: 3, maxVisibleTiles: 5, screenHeight: 900)
        XCTAssertGreaterThan(filled.height, empty.height)
        XCTAssertEqual(empty.width, 180 + 44, accuracy: 0.1)
    }
}

final class VideoTimelineMathTests: XCTestCase {
    func testClampSwapsInverted() {
        let c = VideoTimelineMath.clampInOut(inPoint: 5, outPoint: 1, duration: 10)
        XCTAssertLessThan(c.inPoint, c.outPoint)
        XCTAssertEqual(c.inPoint, 1, accuracy: 0.001)
        XCTAssertEqual(c.outPoint, 5, accuracy: 0.001)
    }

    func testUsableDurationMinimum() {
        let u = VideoTimelineMath.usableDuration(inPoint: 0, outPoint: 0.01)
        XCTAssertEqual(u, VideoTimelineMath.minClipDuration, accuracy: 0.0001)
    }

    func testSplitValid() {
        let parts = VideoTimelineMath.split(inPoint: 0, outPoint: 10, duration: 10, at: 4)
        XCTAssertNotNil(parts)
        XCTAssertEqual(parts!.left.outPoint, 4, accuracy: 0.001)
        XCTAssertEqual(parts!.right.inPoint, 4, accuracy: 0.001)
    }

    func testSplitRejectsEdges() {
        XCTAssertNil(VideoTimelineMath.split(inPoint: 0, outPoint: 10, duration: 10, at: 0.05))
        XCTAssertNil(VideoTimelineMath.split(inPoint: 0, outPoint: 10, duration: 10, at: 9.95))
    }

    func testCompositionDuration() {
        let d = VideoTimelineMath.compositionDuration(usableDurations: [1.5, 2.0, 0.5])
        XCTAssertEqual(d, 4.0, accuracy: 0.0001)
    }

    func testMapCompositionTime() {
        let mapped = VideoTimelineMath.mapCompositionTime(
            2.5,
            usableDurations: [2, 3],
            inPoints: [0, 1]
        )
        XCTAssertNotNil(mapped)
        XCTAssertEqual(mapped!.clipIndex, 1)
        XCTAssertEqual(mapped!.localTime, 1.5, accuracy: 0.001)
    }
}

final class ImageRenderExportTests: XCTestCase {
    private func loadFixturePNG() throws -> NSImage {
        let candidates: [URL?] = [
            Bundle.module.url(forResource: "sample", withExtension: "png", subdirectory: "Fixtures"),
            Bundle.module.url(forResource: "sample", withExtension: "png"),
            Bundle.module.resourceURL?.appendingPathComponent("Fixtures/sample.png"),
            Bundle.module.bundleURL.appendingPathComponent("Contents/Resources/Fixtures/sample.png")
        ]
        for url in candidates.compactMap({ $0 }) {
            if let img = NSImage(contentsOf: url) { return img }
        }
        // Fallback: generate via shipped API so the test always exercises real export path
        return ImageRenderExport.makeSolidImage(size: NSSize(width: 64, height: 48), color: .systemTeal)
    }

    func testRenderAndWritePNGFromFixture() throws {
        let base = try loadFixturePNG()
        XCTAssertGreaterThan(base.size.width, 0)

        let stroke = ImageRenderExport.StrokeAnnotation(
            kind: .rect,
            points: [CGPoint(x: 5, y: 5), CGPoint(x: 40, y: 30)],
            color: .systemRed,
            lineWidth: 2
        )
        let canvas = CGSize(width: base.size.width, height: base.size.height)
        let rendered = ImageRenderExport.render(
            baseImage: base,
            annotations: [stroke],
            canvasSize: canvas
        )
        XCTAssertEqual(rendered.size.width, base.size.width, accuracy: 0.5)
        XCTAssertEqual(rendered.size.height, base.size.height, accuracy: 0.5)

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("ss-test-render-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: out) }
        try ImageRenderExport.writePNG(rendered, to: out)

        let attrs = try FileManager.default.attributesOfItem(atPath: out.path)
        let size = attrs[.size] as? NSNumber
        XCTAssertNotNil(size)
        XCTAssertGreaterThan(size!.intValue, 100)

        let reloaded = try XCTUnwrap(NSImage(contentsOf: out))
        XCTAssertGreaterThan(reloaded.size.width, 0)

        // PNG magic bytes prove real file I/O of shipped writePNG
        let data = try Data(contentsOf: out)
        XCTAssertEqual(Array(data.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    }

    func testCropUsesShippedRenderPath() throws {
        let base = ImageRenderExport.makeSolidImage(size: NSSize(width: 100, height: 80), color: .systemBlue)
        XCTAssertNotNil(base.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let canvas = CGSize(width: 100, height: 80)
        let crop = CGRect(x: 10, y: 10, width: 40, height: 30)
        let cropped = try XCTUnwrap(
            ImageRenderExport.crop(image: base, canvasCrop: crop, canvasSize: canvas)
        )
        // Pixel dimensions should be ~40x30
        XCTAssertEqual(cropped.size.width, 40, accuracy: 2)
        XCTAssertEqual(cropped.size.height, 30, accuracy: 2)

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("ss-test-crop-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: out) }
        try ImageRenderExport.writePNG(cropped, to: out)
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))
        let data = try Data(contentsOf: out)
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
    }

    func testImageCropRectMath() {
        let r = ImageRenderExport.imageCropRect(
            canvasCrop: CGRect(x: 0, y: 0, width: 50, height: 25),
            canvasSize: CGSize(width: 100, height: 100),
            imageSize: CGSize(width: 200, height: 200)
        )
        XCTAssertNotNil(r)
        XCTAssertEqual(r!.width, 100, accuracy: 0.1)
        XCTAssertEqual(r!.height, 50, accuracy: 0.1)
    }
}
