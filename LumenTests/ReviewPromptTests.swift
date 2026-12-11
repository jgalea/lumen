import XCTest
@testable import Lumen

@MainActor
final class ReviewPromptTests: XCTestCase {
    private var suite: String!
    private var defaults: UserDefaults!

    override func setUp() async throws {
        suite = "ReviewPromptTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    /// One app launch that keeps a card live long enough to count.
    private func liveLaunch(version: String = "1.2.0") -> ReviewPrompt {
        let prompt = ReviewPrompt(defaults: defaults, version: version)
        prompt.noteLiveUse()
        return prompt
    }

    func testNeverAsksOnTheFirstLaunch() {
        XCTAssertFalse(liveLaunch().shouldAsk(isRecording: false))
    }

    func testAsksAfterAFewLiveLaunches() {
        XCTAssertFalse(liveLaunch().shouldAsk(isRecording: false))
        XCTAssertFalse(liveLaunch().shouldAsk(isRecording: false))
        XCTAssertTrue(liveLaunch().shouldAsk(isRecording: false))
    }

    func testOneLaunchCountsOnce() {
        let prompt = ReviewPrompt(defaults: defaults, version: "1.2.0")
        for _ in 0..<5 { prompt.noteLiveUse() }
        XCTAssertFalse(prompt.shouldAsk(isRecording: false))
    }

    func testWaitsForTheRecordingToEnd() {
        _ = liveLaunch()
        _ = liveLaunch()
        let prompt = liveLaunch()
        XCTAssertFalse(prompt.shouldAsk(isRecording: true))
        XCTAssertTrue(prompt.shouldAsk(isRecording: false))
    }

    func testAsksOncePerVersion() {
        _ = liveLaunch()
        _ = liveLaunch()
        XCTAssertTrue(liveLaunch().shouldAsk(isRecording: false))
        for _ in 0..<4 { XCTAssertFalse(liveLaunch().shouldAsk(isRecording: false)) }
        _ = liveLaunch(version: "1.3.0")
        _ = liveLaunch(version: "1.3.0")
        XCTAssertTrue(liveLaunch(version: "1.3.0").shouldAsk(isRecording: false))
    }
}
