import XCTest
@testable import Lumen

final class ProGateTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        try XCTUnwrap(UserDefaults(suiteName: "ProGateTests.\(UUID().uuidString)"))
    }

    func testSavedProEffectsAreOffWithoutPro() throws {
        let defaults = try defaults()
        let s = DisplaySettings(defaults: defaults)
        s.look = SavedLook.builtIn.first { $0.name == "Living Room TV" }!.look
        s.look.lcd.enabled = true

        let again = DisplaySettings(defaults: defaults)
        let free = again.look.allowed(isPro: false)
        XCTAssertFalse(free.retro.enabled)
        XCTAssertFalse(free.lcd.enabled)
        XCTAssertFalse(free.composite.enabled)
        XCTAssertTrue(again.look.retro.enabled, "the saved setting is kept for after a purchase")
        XCTAssertTrue(again.look.composite.enabled)
        XCTAssertEqual(again.look.allowed(isPro: true), again.look)
    }

    func testFreeLookKeepsEverythingElse() {
        var look = Look()
        look.scaleMode = .integer
        look.aspect = .r4x3
        look.crop = 0.05
        look.sharpPixels = true
        look.picture.contrast = 1.4
        look.retro.curvature = 0.2
        look.retro.enabled = true
        var expected = look
        expected.retro.enabled = false
        XCTAssertEqual(look.allowed(isPro: false), expected)
    }

    func testOldSettingsWithEffectsFallBackWithoutPro() throws {
        let old = #"{"look":{"retro":{"enabled":true},"lcd":{"enabled":true,"handheldColors":true},"composite":{"enabled":true}}}"#
        let stored = try JSONDecoder().decode(DisplaySettings.Stored.self, from: Data(old.utf8))
        let free = stored.look.allowed(isPro: false)
        XCTAssertFalse(free.retro.enabled)
        XCTAssertFalse(free.lcd.enabled)
        XCTAssertFalse(free.composite.enabled)
        XCTAssertTrue(stored.look.allowed(isPro: true).retro.enabled)
    }

    func testOnlyCleanIsAFreeLook() {
        XCTAssertEqual(SavedLook.builtIn.filter { $0.proFeature == nil }.map(\.name), ["Clean"])
        XCTAssertTrue(SavedLook.builtIn.dropFirst().allSatisfy { $0.proFeature == .looks })
        XCTAssertEqual(SavedLook(name: "Mine", look: Look()).proFeature, .savedLooks)
    }

    func testProPresetsAskForTheirFeature() {
        for preset in ["retro", "lcd", "aperture", "slot", "shadow", "composite", "handheldcolors"] {
            XCTAssertEqual(ProFeature.required(forPreset: preset), .effects, preset)
        }
        for preset in ["arcade", "livingroom", "colourhandheld"] {
            XCTAssertEqual(ProFeature.required(forPreset: preset), .looks, preset)
        }
        XCTAssertEqual(ProFeature.required(forPreset: "pip"), .pictureInPicture)
        let camera: [String: ProFeature] = ["peaking": .focusPeaking, "zebras": .zebras, "falsecolor": .falseColor, "waveform": .waveform, "vectorscope": .vectorscope, "histogram": .histogram,
                                            "guides": .frameGuides, "desqueeze": .desqueeze, "lut": .luts]
        for (preset, feature) in camera {
            XCTAssertEqual(ProFeature.required(forPreset: preset), feature, preset)
        }
        for preset in ["neutral", "stats", "game", "fill", "aspect43", "crop", "mirror", "zoom", "freeze", "dim", "picture"] {
            XCTAssertNil(ProFeature.required(forPreset: preset), preset)
        }
    }

    func testCameraToolsAreOffWithoutProAndComeBackWithIt() throws {
        let defaults = try defaults()
        let s = DisplaySettings(defaults: defaults)
        s.camera.peaking = true
        s.camera.peakingColor = .green
        s.camera.zebras = true
        s.camera.falseColor = true
        s.camera.waveform = true
        s.camera.vectorscope = true
        s.camera.histogram = true
        s.camera.guides = true
        s.camera.frameLine = .r185
        s.camera.desqueeze = .x150
        s.camera.lutName = "Rec709.cube"
        s.camera.lut = true

        let again = DisplaySettings(defaults: defaults)
        let free = again.camera.allowed(isPro: false)
        XCTAssertFalse(free.peaking)
        XCTAssertFalse(free.zebras)
        XCTAssertFalse(free.falseColor)
        XCTAssertFalse(free.waveform)
        XCTAssertFalse(free.vectorscope)
        XCTAssertFalse(free.histogram)
        XCTAssertFalse(free.guides)
        XCTAssertEqual(free.desqueeze, .off)
        XCTAssertFalse(free.lut)
        XCTAssertEqual(free.peakingColor, .green, "settings under each tool are kept")
        XCTAssertEqual(free.frameLine, .r185)
        XCTAssertEqual(free.lutName, "Rec709.cube")
        XCTAssertEqual(again.camera, s.camera, "the saved choices are untouched")
        XCTAssertEqual(again.camera.allowed(isPro: true), again.camera)

        var config = RenderConfig()
        config.camera = free
        XCTAssertEqual(config.framing.desqueeze, 1, "a free copy doesn't stretch the picture")
    }

    func testPaywallLinesAreDistinct() {
        let lines = ProFeature.allCases.map(\.rawValue)
        XCTAssertEqual(lines.count, 15)
        XCTAssertEqual(Set(lines).count, lines.count)
    }
}
