import CoreVideo
import XCTest
@testable import Lumen

final class SignalTests: XCTestCase {
    private func buffer(luma: UInt8, chroma: UInt8 = 128) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &out)
        let b = try XCTUnwrap(out)
        CVPixelBufferLockBaseAddress(b, [])
        memset(CVPixelBufferGetBaseAddressOfPlane(b, 0), Int32(luma), CVPixelBufferGetBytesPerRowOfPlane(b, 0) * 64)
        memset(CVPixelBufferGetBaseAddressOfPlane(b, 1), Int32(chroma), CVPixelBufferGetBytesPerRowOfPlane(b, 1) * 32)
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    func testBlackAndLitFrames() throws {
        XCTAssertTrue(SignalMonitor.isBlack(try buffer(luma: 16)))
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 120)))
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 16, chroma: 200)))
    }

    func testSilenceTriggersAfterOneAndAHalfSeconds() {
        XCTAssertFalse(SignalMonitor.evaluate(since: 0, lastFrame: 10, lastLit: 10, now: 11.4))
        XCTAssertTrue(SignalMonitor.evaluate(since: 0, lastFrame: 10, lastLit: 10, now: 11.6))
    }

    func testBlackNeedsThreeContinuousSeconds() {
        XCTAssertFalse(SignalMonitor.evaluate(since: 0, lastFrame: 12.9, lastLit: 10, now: 12.9))
        XCTAssertTrue(SignalMonitor.evaluate(since: 0, lastFrame: 13.1, lastLit: 10, now: 13.1))
    }

    func testNoFramesCountsFromStart() {
        XCTAssertFalse(SignalMonitor.evaluate(since: 5, lastFrame: nil, lastLit: nil, now: 6))
        XCTAssertTrue(SignalMonitor.evaluate(since: 5, lastFrame: nil, lastLit: nil, now: 6.6))
    }

    func testMonitorFlagsContinuousBlackThenClearsOnPicture() throws {
        let m = SignalMonitor()
        let t = CACurrentMediaTime()
        let black = try buffer(luma: 16)
        for i in 0..<240 { m.offer(black, at: t + Double(i) / 60) }
        XCTAssertFalse(m.noPicture(at: t + 2.5))
        XCTAssertTrue(m.noPicture(at: t + 4.0))
        let lit = try buffer(luma: 120)
        m.offer(lit, at: t + 4.0)
        XCTAssertFalse(m.noPicture(at: t + 4.1))
    }
}
