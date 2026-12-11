import XCTest
@testable import Lumen

final class FramePacerTests: XCTestCase {
    private let queued = 0.010
    private let free = 0.0002

    /// Draws `frames` frames that each waited `wait` for a drawable, skipping when asked, and returns the skips.
    private func draw(_ pacer: inout FramePacer, frames: Int, wait: TimeInterval) -> Int {
        var skips = 0
        for _ in 0..<frames {
            if pacer.takeSkip() {
                skips += 1
                continue
            }
            pacer.drew(waited: wait)
        }
        return skips
    }

    func testFramesThatGetADrawableStraightAwayAreAllDrawn() {
        var pacer = FramePacer()
        XCTAssertEqual(draw(&pacer, frames: 600, wait: free), 0)
    }

    func testAnOddSlowFrameIsntSkipped() {
        var pacer = FramePacer()
        for i in 0..<600 { pacer.drew(waited: i % 3 == 0 ? queued : free) }
        XCTAssertFalse(pacer.takeSkip())
    }

    func testAQueuedFrameIsSkippedOnceThenDrawingCarriesOn() {
        var pacer = FramePacer()
        for _ in 1..<FramePacer.lateRun { pacer.drew(waited: queued) }
        XCTAssertFalse(pacer.takeSkip())
        pacer.drew(waited: queued)
        XCTAssertTrue(pacer.takeSkip())
        XCTAssertFalse(pacer.takeSkip(), "One request, one skipped frame")
        XCTAssertEqual(draw(&pacer, frames: 600, wait: free), 0)
    }

    func testSkipsBackOffWhenWaitingDoesntStop() {
        var pacer = FramePacer()
        // A GPU that can't keep up waits for every drawable; skipping can't fix it, so skips get rarer.
        let first = draw(&pacer, frames: 30 * 60, wait: queued)
        let later = draw(&pacer, frames: 30 * 60, wait: queued)
        XCTAssertGreaterThan(first, later)
        XCTAssertLessThanOrEqual(later, 30 * 60 / FramePacer.maxLateRun + 1)
    }

    func testAClearedQueueResetsTheBackOff() {
        var pacer = FramePacer()
        _ = draw(&pacer, frames: 600, wait: queued)
        pacer.drew(waited: free)
        for _ in 0..<FramePacer.lateRun { pacer.drew(waited: queued) }
        XCTAssertTrue(pacer.takeSkip())
    }

    func testFullScreenOnAFastDisplayGetsAThirdDrawable() {
        XCTAssertEqual(FramePacer.drawableCount(fullScreen: true, refreshRate: 120), 3)
        XCTAssertEqual(FramePacer.drawableCount(fullScreen: false, refreshRate: 120), 2)
        XCTAssertEqual(FramePacer.drawableCount(fullScreen: true, refreshRate: 60), 2)
        XCTAssertEqual(FramePacer.drawableCount(fullScreen: false, refreshRate: 60), 2)
    }
}
