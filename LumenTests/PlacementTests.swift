import CoreGraphics
import XCTest
@testable import Lumen

final class PlacementTests: XCTestCase {
    let hd = CGSize(width: 1920, height: 1080)
    let ipad = CGSize(width: 2732, height: 2048)

    func testFitLetterboxesTopAndBottom() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit)
        XCTAssertEqual(p.dest.width, 2732)
        XCTAssertEqual(p.dest.height, 1537)
        XCTAssertEqual(p.dest.minX, 0)
        XCTAssertEqual(p.dest.minY, 255)
        XCTAssertEqual(p.uv, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testFillCropsSidesAndCoversScreen() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fill)
        XCTAssertEqual(p.dest, CGRect(origin: .zero, size: ipad))
        XCTAssertEqual(p.uv.height, 1, accuracy: 1e-9)
        XCTAssertLessThan(p.uv.width, 1)
        XCTAssertEqual(p.uv.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(p.uv.width, (2732.0 / 2048.0) / (1920.0 / 1080.0), accuracy: 1e-9)
    }

    func testStretchUsesWholeScreen() {
        let p = Placement.compute(source: hd, container: ipad, mode: .stretch)
        XCTAssertEqual(p.dest, CGRect(origin: .zero, size: ipad))
    }

    func testIntegerScaleUsesWholeMultiples() {
        let p = Placement.compute(source: CGSize(width: 320, height: 240), container: ipad, mode: .integer)
        XCTAssertEqual(p.dest.size, CGSize(width: 2560, height: 1920))
        XCTAssertEqual(p.dest.minX, 86)
        XCTAssertEqual(p.dest.minY, 64)
    }

    func testIntegerScaleFallsBackToFitWhenSourceIsLarger() {
        let p = Placement.compute(source: CGSize(width: 3840, height: 2160), container: ipad, mode: .integer)
        let fit = Placement.compute(source: CGSize(width: 3840, height: 2160), container: ipad, mode: .fit)
        XCTAssertEqual(p, fit)
        XCTAssertLessThanOrEqual(p.dest.width, ipad.width)
    }

    func testDegenerateSizesReturnFullContainer() {
        let p = Placement.compute(source: .zero, container: ipad, mode: .fit)
        XCTAssertEqual(p.dest, CGRect(origin: .zero, size: ipad))
    }
}

final class SettingsPersistenceTests: XCTestCase {
    func testSettingsRoundTripThroughDefaults() {
        let suite = "lumen.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = DisplaySettings(defaults: defaults)
        a.scaleMode = .integer
        a.retro.enabled = true
        a.picture.saturation = 0.25
        a.luminance = 0.4

        let b = DisplaySettings(defaults: defaults)
        XCTAssertEqual(b.scaleMode, .integer)
        XCTAssertTrue(b.retro.enabled)
        XCTAssertEqual(b.picture.saturation, 0.25)
        XCTAssertEqual(b.luminance, 0.4)
    }
}

final class VideoModeTests: XCTestCase {
    func testPrefers1080pAtHighestFrameRate() {
        let modes = [VideoMode(width: 3840, height: 2160, fps: 30), VideoMode(width: 1920, height: 1080, fps: 30),
                     VideoMode(width: 1920, height: 1080, fps: 60), VideoMode(width: 1280, height: 720, fps: 60)]
        XCTAssertEqual(CaptureManager.preferredMode(in: modes), VideoMode(width: 1920, height: 1080, fps: 60))
    }

    func testFallsBackToFirstModeWithout1080p() {
        let modes = [VideoMode(width: 1280, height: 720, fps: 60), VideoMode(width: 640, height: 480, fps: 30)]
        XCTAssertEqual(CaptureManager.preferredMode(in: modes), modes[0])
    }
}
