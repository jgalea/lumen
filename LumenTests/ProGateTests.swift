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
        for preset in ["neutral", "stats", "game", "fill", "aspect43", "crop", "mirror", "zoom", "freeze", "dim", "picture"] {
            XCTAssertNil(ProFeature.required(forPreset: preset), preset)
        }
    }

    func testPaywallLinesAreDistinct() {
        let lines = ProFeature.allCases.map(\.rawValue)
        XCTAssertEqual(lines.count, 6)
        XCTAssertEqual(Set(lines).count, lines.count)
    }
}
