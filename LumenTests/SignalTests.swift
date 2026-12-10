import CoreVideo
import XCTest
@testable import Lumen

final class SignalTests: XCTestCase {
    private func buffer(luma: UInt8, chroma: UInt8 = 128, lit: (x: Int, y: Int, size: Int, luma: UInt8)? = nil) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, nil, &out)
        let b = try XCTUnwrap(out)
        CVPixelBufferLockBaseAddress(b, [])
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        let y = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(b, 0)).assumingMemoryBound(to: UInt8.self)
        memset(y, Int32(luma), yRow * 64)
        memset(CVPixelBufferGetBaseAddressOfPlane(b, 1), Int32(chroma), CVPixelBufferGetBytesPerRowOfPlane(b, 1) * 32)
        if let lit {
            for py in lit.y..<(lit.y + lit.size) {
                for px in lit.x..<(lit.x + lit.size) { y[py * yRow + px] = lit.luma }
            }
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    private func rgbBuffer(value: UInt8) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &out)
        let b = try XCTUnwrap(out)
        CVPixelBufferLockBaseAddress(b, [])
        memset(CVPixelBufferGetBaseAddress(b), Int32(value), CVPixelBufferGetBytesPerRow(b) * 64)
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    func testBlackAndLitFrames() throws {
        XCTAssertTrue(SignalMonitor.isBlack(try buffer(luma: 16)))
        XCTAssertTrue(SignalMonitor.isBlack(try buffer(luma: 18, chroma: 130)))
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 120)))
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 16, chroma: 200)))
        XCTAssertTrue(SignalMonitor.isBlack(try rgbBuffer(value: 6)))
        XCTAssertFalse(SignalMonitor.isBlack(try rgbBuffer(value: 14)))
    }

    func testDarkSceneIsNotBlack() throws {
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 30, lit: (x: 40, y: 12, size: 2, luma: 60))))
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 22)))
    }

    func testSmallDetailOnBlackIsNotBlack() throws {
        XCTAssertFalse(SignalMonitor.isBlack(try buffer(luma: 16, lit: (x: 25, y: 41, size: 4, luma: 100))))
    }

    func testSilenceTriggersAfterOneAndAHalfSeconds() {
        XCTAssertFalse(SignalMonitor.evaluate(since: 0, lastFrame: 10, lastLit: 10, now: 11.4))
        XCTAssertTrue(SignalMonitor.evaluate(since: 0, lastFrame: 10, lastLit: 10, now: 11.6))
    }

    func testBlackNeedsFiveContinuousSeconds() {
        XCTAssertFalse(SignalMonitor.evaluate(since: 0, lastFrame: 14.9, lastLit: 10, now: 14.9))
        XCTAssertTrue(SignalMonitor.evaluate(since: 0, lastFrame: 15.1, lastLit: 10, now: 15.1))
    }

    func testNoFramesCountsFromStart() {
        XCTAssertFalse(SignalMonitor.evaluate(since: 5, lastFrame: nil, lastLit: nil, now: 6))
        XCTAssertTrue(SignalMonitor.evaluate(since: 5, lastFrame: nil, lastLit: nil, now: 6.6))
    }

    func testMonitorFlagsContinuousBlackThenClearsOnPicture() throws {
        let m = SignalMonitor()
        let t = CACurrentMediaTime()
        let black = try buffer(luma: 16)
        for i in 0..<360 { m.offer(black, at: t + Double(i) / 60) }
        XCTAssertFalse(m.noPicture(at: t + 4.5))
        XCTAssertTrue(m.noPicture(at: t + 6.0))
        let lit = try buffer(luma: 120)
        m.offer(lit, at: t + 6.0)
        XCTAssertFalse(m.noPicture(at: t + 6.1))
    }

    func testDarkSceneKeepsThePictureUp() throws {
        let m = SignalMonitor()
        let t = CACurrentMediaTime()
        let dark = try buffer(luma: 30, lit: (x: 40, y: 12, size: 2, luma: 60))
        for i in 0..<480 { m.offer(dark, at: t + Double(i) / 60) }
        XCTAssertFalse(m.noPicture(at: t + 8.0))
    }
}
