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

    func testContentRectDropsBlackBars() {
        // A 4:3 picture inside a 16:9 frame fills a 4:3 screen once the bars are cut.
        var framing = Framing()
        framing.content = CGRect(x: 0.125, y: 0, width: 0.75, height: 1)
        let p = Placement.compute(source: CGSize(width: 1920, height: 1080), container: CGSize(width: 1024, height: 768), mode: .fit, framing: framing)
        XCTAssertEqual(p.dest, CGRect(x: 0, y: 0, width: 1024, height: 768))
        XCTAssertEqual(p.uv.minX, 0.125, accuracy: 1e-6)
        XCTAssertEqual(p.uv.width, 0.75, accuracy: 1e-6)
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

    func testPixelPerfectPictureRectUsesTheDrawablesPixels() {
        // A 1080p card on a 13-inch iPad: 2732x2048 pixels fit the source once over, while 1366x1024 points don't.
        let screen = CGSize(width: 1366, height: 1024)
        let r = Placement.pictureRect(source: hd, container: screen, scale: 2, mode: .integer)
        XCTAssertEqual(r, CGRect(x: 203, y: 242, width: 960, height: 540))
        let drawn = Placement.compute(source: hd, container: ipad, mode: .integer).dest
        XCTAssertEqual(r, CGRect(x: drawn.minX / 2, y: drawn.minY / 2, width: drawn.width / 2, height: drawn.height / 2))
        XCTAssertNotEqual(Placement.pictureRect(source: hd, container: screen, mode: .integer), r,
                          "working in points picks a different scale, which is the bug this guards")
    }

    func testPictureRectAtScaleMatchesPointsForOtherModes() {
        let screen = CGSize(width: 1366, height: 1024)
        for mode in [ScaleMode.fit, .fill, .stretch] {
            let points = Placement.pictureRect(source: hd, container: screen, mode: mode)
            let scaled = Placement.pictureRect(source: hd, container: screen, scale: 2, mode: mode)
            XCTAssertEqual(scaled.minX, points.minX, accuracy: 1, "\(mode)")
            XCTAssertEqual(scaled.width, points.width, accuracy: 1, "\(mode)")
            XCTAssertEqual(scaled.height, points.height, accuracy: 1, "\(mode)")
        }
    }

    func testCropTrimsEveryEdgeAndKeepsShape() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(crop: 0.1))
        XCTAssertEqual(p.uv.minX, 0.1, accuracy: 1e-9)
        XCTAssertEqual(p.uv.minY, 0.1, accuracy: 1e-9)
        XCTAssertEqual(p.uv.width, 0.8, accuracy: 1e-9)
        XCTAssertEqual(p.uv.height, 0.8, accuracy: 1e-9)
        XCTAssertEqual(p.dest.width / p.dest.height, 1920.0 / 1080.0, accuracy: 0.002)
    }

    func testCropIsCapped() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(crop: 0.9))
        XCTAssertEqual(p.uv.minX, Framing.maxCrop, accuracy: 1e-9)
    }

    func testAspectOverrideReshapesTheSource() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(aspect: 4.0 / 3.0))
        XCTAssertEqual(p.dest.height, 2048)
        XCTAssertEqual(p.dest.width, 2731)
        XCTAssertEqual(p.uv, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testZoomShowsTheCentreAtTwiceTheSize() {
        let base = Placement.compute(source: hd, container: ipad, mode: .fit)
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(zoom: 2))
        XCTAssertEqual(p.dest, CGRect(origin: .zero, size: ipad))
        XCTAssertEqual(p.uv.width, 0.5, accuracy: 1e-9)
        // The fitted picture sits on whole pixels, so its centre can be half a pixel off the screen's.
        XCTAssertEqual(p.uv.midX, 0.5, accuracy: 1e-3)
        XCTAssertEqual(p.uv.midY, 0.5, accuracy: 1e-3)
        XCTAssertEqual(p.uv.height, ipad.height / (base.dest.height * 2), accuracy: 1e-9)
    }

    func testPanStopsAtTheEdgeOfThePicture() {
        let base = Placement.compute(source: hd, container: ipad, mode: .fit)
        let clamped = Placement.clampedPan(CGPoint(x: 5, y: 5), zoom: 2, dest: base.dest, container: ipad)
        XCTAssertEqual(clamped.x, 0.5, accuracy: 1e-9)
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(zoom: 2, pan: CGPoint(x: 5, y: 0)))
        XCTAssertEqual(p.uv.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(p.dest.minX, 0, accuracy: 1e-9)
    }

    func testPanIsZeroOnAnAxisThatStillFits() {
        let tall = CGSize(width: 2048, height: 2732)
        let base = Placement.compute(source: hd, container: tall, mode: .fit)
        let clamped = Placement.clampedPan(CGPoint(x: 0, y: 0.3), zoom: 1.2, dest: base.dest, container: tall)
        XCTAssertEqual(clamped.y, 0)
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
        a.look.scaleMode = .integer
        a.look.retro.enabled = true
        a.look.picture.saturation = 0.25
        a.look.aspect = .r4x3
        a.luminance = 0.4
        a.audioDelay = 80
        a.flipHorizontal = true
        a.saveLook(named: "  Mine  ")

        let b = DisplaySettings(defaults: defaults)
        XCTAssertEqual(b.look.scaleMode, .integer)
        XCTAssertTrue(b.look.retro.enabled)
        XCTAssertEqual(b.look.picture.saturation, 0.25)
        XCTAssertEqual(b.look.aspect, .r4x3)
        XCTAssertEqual(b.luminance, 0.4)
        XCTAssertEqual(b.audioDelay, 80)
        XCTAssertTrue(b.flipHorizontal)
        XCTAssertEqual(b.savedLooks.map(\.name), ["Mine"])
        XCTAssertEqual(b.savedLooks.first?.look, a.look)
    }

    /// Settings written by the first release kept the look fields at the top level; they must survive the upgrade.
    func testFirstReleaseSettingsStillLoad() throws {
        let suite = "lumen.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = """
        {"scaleMode":"integer","sharpPixels":true,"upscale":false,"luminance":0.5,
         "picture":{"brightness":0,"contrast":1.2,"saturation":1,"hue":0,"gamma":1},
         "retro":{"enabled":true,"curvature":0.1,"scanlines":0.5,"mask":0.2,"vignette":0.3},
         "audioEnabled":false,"volume":0.7,"keepControlsVisible":true}
        """
        defaults.set(Data(legacy.utf8), forKey: DisplaySettings.key)

        let s = DisplaySettings(defaults: defaults)
        XCTAssertEqual(s.look.scaleMode, .integer)
        XCTAssertTrue(s.look.sharpPixels)
        XCTAssertTrue(s.look.retro.enabled)
        XCTAssertEqual(s.look.retro.curvature, 0.1)
        XCTAssertEqual(s.look.picture.contrast, 1.2)
        XCTAssertEqual(s.luminance, 0.5)
        XCTAssertFalse(s.audioEnabled)
        XCTAssertEqual(s.volume, 0.7)
        XCTAssertTrue(s.keepControlsVisible)
        XCTAssertEqual(s.look.aspect, .source)
        XCTAssertEqual(s.audioDelay, 0)
    }

    func testBlankLookNamesAreIgnoredAndLooksDelete() {
        let suite = "lumen.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let s = DisplaySettings(defaults: defaults)
        s.saveLook(named: "   ")
        XCTAssertTrue(s.savedLooks.isEmpty)
        s.saveLook(named: "A")
        s.saveLook(named: "B")
        s.deleteLooks(at: IndexSet(integer: 0))
        XCTAssertEqual(s.savedLooks.map(\.name), ["B"])
        XCTAssertEqual(s.allLooks.count, SavedLook.builtIn.count + 1)
    }

    func testCycleScaleModeWraps() {
        let suite = "lumen.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let s = DisplaySettings(defaults: defaults)
        var seen: [ScaleMode] = []
        for _ in ScaleMode.allCases { s.cycleScaleMode(); seen.append(s.look.scaleMode) }
        XCTAssertEqual(Set(seen), Set(ScaleMode.allCases))
        XCTAssertEqual(s.look.scaleMode, .fit)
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

final class RetroLookTests: XCTestCase {
    func testSettingsWithoutNewEffectFieldsStillLoad() throws {
        let json = """
        {"look":{"retro":{"enabled":true,"curvature":0.1,"scanlines":0.5,"mask":0.2,"vignette":0.3},
                 "lcd":{"enabled":true,"grid":0.7}}}
        """
        let s = try JSONDecoder().decode(DisplaySettings.Stored.self, from: Data(json.utf8))
        XCTAssertTrue(s.look.retro.enabled)
        XCTAssertEqual(s.look.retro.curvature, 0.1)
        XCTAssertEqual(s.look.retro.maskStyle, .aperture)
        XCTAssertTrue(s.look.lcd.enabled)
        XCTAssertEqual(s.look.lcd.grid, 0.7)
        XCTAssertFalse(s.look.lcd.handheldColors)
        XCTAssertEqual(s.look.composite, .defaults)
    }

    func testUnknownMaskStyleFallsBack() throws {
        let json = #"{"enabled":true,"maskStyle":"future"}"#
        let r = try JSONDecoder().decode(RetroEffect.self, from: Data(json.utf8))
        XCTAssertTrue(r.enabled)
        XCTAssertEqual(r.maskStyle, .aperture)
    }

    func testNewOptionsRoundTrip() throws {
        var look = Look()
        look.retro.maskStyle = .shadow
        look.composite = CompositeEffect(enabled: true, strength: 0.8)
        look.lcd.handheldColors = true
        let back = try JSONDecoder().decode(Look.self, from: JSONEncoder().encode(look))
        XCTAssertEqual(back, look)
    }

    func testBuiltInLooksUseTheNewOptions() {
        let all = SavedLook.builtIn
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        let byName = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0.look) })
        XCTAssertEqual(byName["Arcade CRT"]?.retro.maskStyle, .aperture)
        XCTAssertEqual(byName["Arcade CRT"]?.retro.enabled, true)
        XCTAssertEqual(byName["Living Room TV"]?.retro.maskStyle, .slot)
        XCTAssertEqual(byName["Living Room TV"]?.composite.enabled, true)
        XCTAssertEqual(byName["Colour Handheld"]?.lcd.handheldColors, true)
        XCTAssertEqual(byName["Colour Handheld"]?.lcd.enabled, true)
        XCTAssertEqual(byName["Retro TV"]?.retro.maskStyle, .aperture)
    }
}
