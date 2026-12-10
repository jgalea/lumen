import CoreGraphics
import XCTest
@testable import Lumen

final class CameraToolsTests: XCTestCase {
    // MARK: False colour

    func testFalseColorBandsRiseAndEndUnbounded() {
        let tops = FalseColor.bands.map(\.below)
        XCTAssertGreaterThan(tops.count, 5)
        XCTAssertEqual(tops, tops.sorted())
        XCTAssertEqual(Set(tops).count, tops.count)
        XCTAssertEqual(tops.last, .infinity)
    }

    func testFalseColorMarksTheStandardLevels() {
        func name(_ ire: Float) -> String { FalseColor.band(forIRE: ire).name }
        XCTAssertEqual(name(-5), "Crushed black")
        XCTAssertEqual(name(0), "Crushed black")
        XCTAssertEqual(name(5), "Near black")
        XCTAssertEqual(name(25), "Shadows")
        XCTAssertEqual(name(42), "18% grey")
        XCTAssertEqual(name(50), "Midtones")
        XCTAssertEqual(name(57), "Skin")
        XCTAssertEqual(name(75), "Highlights")
        XCTAssertEqual(name(95), "Near clipping")
        XCTAssertEqual(name(98), "Almost clipped")
        XCTAssertEqual(name(100), "Clipped")
        XCTAssertEqual(name(109), "Clipped")
    }

    func testFalseColorBandEdgesBelongToTheBandAbove() {
        XCTAssertEqual(FalseColor.band(forIRE: 40).name, "18% grey")
        XCTAssertEqual(FalseColor.band(forIRE: 39.99).name, "Shadows")
        XCTAssertEqual(FalseColor.band(forIRE: 99).name, "Clipped")
    }

    func testFalseColorUsesTheExpectedHues() throws {
        func rgb(_ ire: Float) throws -> SIMD3<Float> { try XCTUnwrap(FalseColor.band(forIRE: ire).rgb) }
        let purple = try rgb(1), blue = try rgb(5), green = try rgb(42), pink = try rgb(57), yellow = try rgb(95), red = try rgb(100)
        XCTAssertGreaterThan(purple.z, purple.y)
        XCTAssertGreaterThan(purple.x, purple.y)
        XCTAssertGreaterThan(blue.z, max(blue.x, blue.y))
        XCTAssertGreaterThan(green.y, max(green.x, green.z))
        XCTAssertGreaterThan(pink.x, pink.y)
        XCTAssertGreaterThan(pink.z, pink.y)
        XCTAssertGreaterThan(min(yellow.x, yellow.y), yellow.z)
        XCTAssertEqual(red, SIMD3(1, 0, 0))
        XCTAssertNil(FalseColor.band(forIRE: 25).rgb)
        XCTAssertNil(FalseColor.band(forIRE: 75).rgb)
    }

    func testShaderTableMatchesBands() {
        let table = FalseColor.shaderTable
        XCTAssertEqual(table.count, FalseColor.bands.count)
        for (row, band) in zip(table, FalseColor.bands) {
            if band.below.isFinite {
                XCTAssertEqual(row.x, band.below / 100, accuracy: 1e-6)
            } else {
                XCTAssertGreaterThan(row.x, 100)
            }
            if let c = band.rgb {
                XCTAssertEqual(SIMD3(row.y, row.z, row.w), c)
            } else {
                XCTAssertLessThan(row.y, 0)
            }
        }
    }

    // MARK: Settings

    func testPeakingSensitivityLowersTheEdgeThreshold() {
        var tools = CameraTools()
        tools.peakingSensitivity = 0
        let low = tools.peakingThreshold
        tools.peakingSensitivity = 1
        let high = tools.peakingThreshold
        XCTAssertGreaterThan(low, high)
        XCTAssertGreaterThan(high, 0)
        tools.peakingSensitivity = 5
        XCTAssertEqual(tools.peakingThreshold, high)
    }

    func testOldLooksWithoutCameraToolsLoadWithTheToolsOff() throws {
        let old = #"{"look":{"scaleMode":"fill","crop":0.05,"retro":{"enabled":true}},"luminance":0.8}"#
        let stored = try JSONDecoder().decode(DisplaySettings.Stored.self, from: Data(old.utf8))
        XCTAssertEqual(stored.look.scaleMode, .fill)
        XCTAssertTrue(stored.look.retro.enabled)
        XCTAssertEqual(stored.look.camera, CameraTools.defaults)
    }

    func testPartialCameraToolsFillInDefaults() throws {
        let json = #"{"zebras":true,"zebraLevel":80,"frameLine":"r9x16","desqueeze":"x150"}"#
        let tools = try JSONDecoder().decode(CameraTools.self, from: Data(json.utf8))
        XCTAssertTrue(tools.zebras)
        XCTAssertEqual(tools.zebraLevel, 80)
        XCTAssertEqual(tools.frameLine, .r9x16)
        XCTAssertEqual(tools.desqueeze, .x150)
        XCTAssertFalse(tools.peaking)
        XCTAssertEqual(tools.peakingColor, .red)
        XCTAssertTrue(tools.thirds)
        XCTAssertNil(tools.lutName)
    }

    func testUnknownValuesFallBackInsteadOfDroppingTheLook() throws {
        let json = #"{"look":{"aspect":"r4x3","camera":{"peaking":true,"peakingColor":"magenta","frameLine":"r276","desqueeze":"x300"}}}"#
        let stored = try JSONDecoder().decode(DisplaySettings.Stored.self, from: Data(json.utf8))
        XCTAssertEqual(stored.look.aspect, .r4x3)
        XCTAssertTrue(stored.look.camera.peaking)
        XCTAssertEqual(stored.look.camera.peakingColor, .red)
        XCTAssertEqual(stored.look.camera.frameLine, .r239)
        XCTAssertEqual(stored.look.camera.desqueeze, .off)
    }

    func testCameraToolsRoundTripThroughSettings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "CameraToolsTests.\(UUID().uuidString)"))
        let s = DisplaySettings(defaults: defaults)
        s.look.camera.peaking = true
        s.look.camera.peakingColor = .yellow
        s.look.camera.zebraLevel = 85
        s.look.camera.waveform = true
        s.look.camera.desqueeze = .x180
        s.look.camera.lutName = "Rec709.cube"
        s.look.camera.lut = true
        let again = DisplaySettings(defaults: defaults)
        XCTAssertEqual(again.look.camera, s.look.camera)
    }

    func testSavedLooksKeepTheirCameraTools() throws {
        var look = Look()
        look.camera.falseColor = true
        look.camera.frameLine = .r185
        let data = try JSONEncoder().encode(SavedLook(name: "Shoot", look: look))
        XCTAssertEqual(try JSONDecoder().decode(SavedLook.self, from: data).look.camera, look.camera)
    }

    func testCleanFeedDropsOverlaysButKeepsThePicture() {
        var tools = CameraTools()
        tools.peaking = true
        tools.zebras = true
        tools.falseColor = true
        tools.waveform = true
        tools.guides = true
        tools.desqueeze = .x200
        tools.lut = true
        tools.lutName = "a.cube"
        let clean = tools.cleanFeed
        XCTAssertFalse(clean.peaking || clean.zebras || clean.falseColor || clean.waveform || clean.guides)
        XCTAssertEqual(clean.desqueeze, .x200)
        XCTAssertTrue(clean.lut)
        XCTAssertEqual(clean.lutName, "a.cube")
    }

    // MARK: Guides and waveform

    func testFrameLinesSitCentredInsideThePicture() {
        let picture = CGRect(x: 0, y: 100, width: 1920, height: 1080)
        let scope = CameraOverlay.frame(for: .r239, in: picture)
        XCTAssertEqual(scope.width, 1920)
        XCTAssertEqual(scope.height, 1920 / 2.39, accuracy: 1e-6)
        XCTAssertEqual(scope.midY, picture.midY, accuracy: 1e-6)

        let vertical = CameraOverlay.frame(for: .r9x16, in: picture)
        XCTAssertEqual(vertical.height, 1080)
        XCTAssertEqual(vertical.width, 1080 * 9 / 16, accuracy: 1e-6)
        XCTAssertEqual(vertical.midX, picture.midX, accuracy: 1e-6)

        XCTAssertEqual(CameraOverlay.frame(for: .off, in: picture), picture)
        XCTAssertEqual(CameraOverlay.frame(for: .r1x1, in: picture).size, CGSize(width: 1080, height: 1080))
    }

    func testWaveformPanelStaysInTheBottomLeftCorner() {
        for size in [CGSize(width: 1376, height: 1032), CGSize(width: 1032, height: 1376), CGSize(width: 320, height: 700)] {
            let panel = WaveformLayout.panel(in: size)
            XCTAssertGreaterThan(panel.minX, 0)
            XCTAssertLessThan(panel.maxX, size.width / 2)
            XCTAssertLessThan(panel.maxY, size.height)
            XCTAssertGreaterThan(panel.minY, size.height / 2)
        }
        XCTAssertEqual(WaveformLayout.position(of: WaveformLayout.range.lowerBound), 0)
        XCTAssertEqual(WaveformLayout.position(of: WaveformLayout.range.upperBound), 1)
        XCTAssertLessThan(WaveformLayout.position(of: 1), 1)
    }
}
