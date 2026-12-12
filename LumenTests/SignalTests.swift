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
        let lit = try buffer(luma: 120, lit: (x: 40, y: 12, size: 2, luma: 200))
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

    private func planar(_ format: OSType, luma: UInt8, cb: UInt8, cr: UInt8, noise: UInt8 = 0, ramp: Bool = false, lit: Bool = false) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, format, nil, &out)
        let b = try XCTUnwrap(out)
        CVPixelBufferLockBaseAddress(b, [])
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(b, 0)
        let cRow = CVPixelBufferGetBytesPerRowOfPlane(b, 1)
        let y = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(b, 0)).assumingMemoryBound(to: UInt8.self)
        let c = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(b, 1)).assumingMemoryBound(to: UInt8.self)
        for py in 0..<64 {
            for px in 0..<64 {
                var v = Int(luma) + (ramp ? px * 3 : 0)
                if noise > 0 { v += (px * 7 + py * 13) % (Int(noise) * 2 + 1) - Int(noise) }
                if lit, (40..<44).contains(px), (12..<16).contains(py) { v += 40 }
                y[py * yRow + px] = UInt8(clamping: v)
            }
        }
        for py in 0..<32 {
            for px in 0..<32 {
                c[py * cRow + px * 2] = cb
                c[py * cRow + px * 2 + 1] = cr
            }
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    private func bgra(blue: UInt8, green: UInt8, red: UInt8, ramp: Bool = false) throws -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &out)
        let b = try XCTUnwrap(out)
        CVPixelBufferLockBaseAddress(b, [])
        let row = CVPixelBufferGetBytesPerRow(b)
        let p = try XCTUnwrap(CVPixelBufferGetBaseAddress(b)).assumingMemoryBound(to: UInt8.self)
        for py in 0..<64 {
            for px in 0..<64 {
                let i = py * row + px * 4
                p[i] = UInt8(clamping: Int(blue) + (ramp ? px * 3 : 0))
                p[i + 1] = green
                p[i + 2] = red
                p[i + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(b, [])
        return b
    }

    private func picture(after frame: CVPixelBuffer) -> Bool {
        let m = SignalMonitor()
        let t = CACurrentMediaTime()
        for i in 0..<480 { m.offer(frame, at: t + Double(i) / 60) }
        return !m.noPicture(at: t + 8.0)
    }

    private let video = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    private let full = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange

    func testFlatBlueFrameIsNoPicture() throws {
        XCTAssertFalse(picture(after: try planar(video, luma: 20, cb: 170, cr: 120)))
        XCTAssertFalse(picture(after: try planar(video, luma: 20, cb: 170, cr: 120, noise: 1)))
        XCTAssertFalse(picture(after: try planar(full, luma: 12, cb: 175, cr: 118)))
        XCTAssertFalse(picture(after: try bgra(blue: 24, green: 0, red: 0)))
    }

    func testFlatGreyAndBlackAreNoPicture() throws {
        XCTAssertFalse(picture(after: try planar(video, luma: 120, cb: 128, cr: 128)))
        XCTAssertFalse(picture(after: try planar(full, luma: 128, cb: 128, cr: 128)))
        XCTAssertFalse(picture(after: try bgra(blue: 128, green: 128, red: 128)))
        XCTAssertFalse(picture(after: try planar(video, luma: 16, cb: 128, cr: 128)))
        XCTAssertFalse(picture(after: try bgra(blue: 0, green: 0, red: 0)))
    }

    func testGradientAndNoisyDarkSceneAreAPicture() throws {
        XCTAssertTrue(picture(after: try planar(video, luma: 20, cb: 128, cr: 128, ramp: true)))
        XCTAssertTrue(picture(after: try planar(full, luma: 20, cb: 128, cr: 128, ramp: true)))
        XCTAssertTrue(picture(after: try bgra(blue: 20, green: 0, red: 0, ramp: true)))
        XCTAssertTrue(picture(after: try planar(video, luma: 22, cb: 170, cr: 120, noise: 6)))
        XCTAssertTrue(picture(after: try planar(video, luma: 22, cb: 170, cr: 120, noise: 1, lit: true)))
    }

    func testFlatFrameClearsOnPicture() throws {
        let m = SignalMonitor()
        let t = CACurrentMediaTime()
        let blue = try planar(video, luma: 20, cb: 170, cr: 120)
        for i in 0..<360 { m.offer(blue, at: t + Double(i) / 60) }
        XCTAssertTrue(m.noPicture(at: t + 6.0))
        m.offer(try planar(video, luma: 20, cb: 128, cr: 128, ramp: true), at: t + 6.0)
        XCTAssertFalse(m.noPicture(at: t + 6.1))
    }
}
