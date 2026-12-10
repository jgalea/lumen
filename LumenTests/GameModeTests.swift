import XCTest
@testable import Lumen

final class GameModeTests: XCTestCase {
    private func mode(_ w: Int32, _ h: Int32, _ fps: Double) -> VideoMode { VideoMode(width: w, height: h, fps: fps) }

    func testLowestLatencyKeeps1080pWhenItRunsAtTheFastestRate() {
        let modes = [mode(1920, 1080, 60), mode(1280, 720, 60), mode(640, 480, 60), mode(1280, 720, 30), mode(1920, 1080, 30)]
        XCTAssertEqual(CaptureManager.lowestLatencyMode(in: modes), mode(1920, 1080, 60))
    }

    func testLowestLatencyDropsBelow1080pWhen1080pIsSlower() {
        let modes = [mode(1920, 1080, 30), mode(1280, 720, 60), mode(1600, 900, 60)]
        XCTAssertEqual(CaptureManager.lowestLatencyMode(in: modes), mode(1280, 720, 60))
    }

    func testLowestLatencyIgnoresModesBelow720pEvenIfFaster() {
        let modes = [mode(1920, 1080, 30), mode(1280, 720, 30), mode(640, 480, 60)]
        XCTAssertEqual(CaptureManager.lowestLatencyMode(in: modes), mode(1280, 720, 30))
    }

    func testLowestLatencyFallsBackWhenNothingIs720p() {
        let modes = [mode(640, 480, 60), mode(320, 240, 60)]
        XCTAssertEqual(CaptureManager.lowestLatencyMode(in: modes), CaptureManager.preferredMode(in: modes))
    }

    func testGameModeRoundTripKeepsSavedValues() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "GameModeTests.\(UUID().uuidString)"))
        let s = DisplaySettings(defaults: defaults)
        s.look.upscale = true
        s.audioDelay = 120
        s.gameMode = true
        let again = DisplaySettings(defaults: defaults)
        XCTAssertTrue(again.gameMode)
        XCTAssertTrue(again.look.upscale)
        XCTAssertEqual(again.audioDelay, 120)
    }

    func testOldSettingsWithoutGameModeStillLoad() throws {
        let old = #"{"luminance":0.7,"audioDelay":80,"showStats":true}"#
        let stored = try JSONDecoder().decode(DisplaySettings.Stored.self, from: Data(old.utf8))
        XCTAssertFalse(stored.gameMode)
        XCTAssertEqual(stored.audioDelay, 80)
        XCTAssertTrue(stored.showStats)
    }
}
