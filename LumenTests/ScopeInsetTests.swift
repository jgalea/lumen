import CoreGraphics
import XCTest
@testable import Lumen

final class ScopeInsetTests: XCTestCase {
    func testRecordingDropsEveryScope() {
        var camera = CameraTools()
        camera.waveform = true
        camera.vectorscope = true
        camera.histogram = true
        let recorded = RenderConfig(camera: camera).recorded
        XCTAssertTrue(recorded.camera.activeScopes.isEmpty)
    }

    func testBiggerBrightnessBarLiftsTheScopes() {
        let size = CGSize(width: 1032, height: 1376)
        let normal = ScopeLayout.panels(Scope.allCases, in: size, insets: ScopeInsets())
        let grown = ScopeInsets(barGrowth: 0, brightnessGrowth: 10, accessibilitySize: false)
        let lifted = ScopeLayout.panels(Scope.allCases, in: size, insets: grown)
        XCTAssertEqual(Set(lifted.keys), Set(Scope.allCases))
        for scope in Scope.allCases {
            XCTAssertEqual(lifted[scope]!.maxY, normal[scope]!.maxY - 10, "\(scope)")
        }
    }

    func testTopBarGrowthLeavesTheBottomWhereItIs() {
        let insets = ScopeInsets(barGrowth: 30, brightnessGrowth: 0, accessibilitySize: false)
        XCTAssertEqual(insets.bottom, ScopeInsets().bottom)
        XCTAssertGreaterThan(insets.top, ScopeInsets().top)
    }
}
