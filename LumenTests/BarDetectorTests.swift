import CoreGraphics
import CoreVideo
import XCTest
@testable import Lumen

final class BarDetectorTests: XCTestCase {
    /// A 4:3 picture centred in a 16:9 frame, the way a handheld sends a retro game.
    private func pillarboxed(_ format: OSType) -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, format, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let left = 40, right = 280
        if CVPixelBufferIsPlanar(buffer) {
            let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
            let yRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let c = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
            let cRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            for row in 0..<180 {
                for col in 0..<320 { y[row * yRow + col] = (left..<right).contains(col) ? 180 : 16 }
            }
            for row in 0..<90 {
                for i in 0..<320 { c[row * cRow + i] = 128 }
            }
        } else {
            let p = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
            for row in 0..<180 {
                for col in 0..<320 {
                    let v: UInt8 = (left..<right).contains(col) ? 180 : 0
                    let i = row * rowBytes + col * 4
                    p[i] = v; p[i + 1] = v; p[i + 2] = v; p[i + 3] = 255
                }
            }
        }
        return buffer
    }

    private func assertPillarbox(_ rect: CGRect?, file: StaticString = #filePath, line: UInt = #line) {
        guard let rect else { return XCTFail("no picture found", file: file, line: line) }
        XCTAssertEqual(rect.minX, 0.125, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(rect.maxX, 0.875, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(rect.minY, 0, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(rect.maxY, 1, accuracy: 0.001, file: file, line: line)
    }

    func testFindsPillarboxInYUV() {
        assertPillarbox(BarDetector.detect(in: pillarboxed(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)))
    }

    func testFindsPillarboxInBGRA() {
        assertPillarbox(BarDetector.detect(in: pillarboxed(kCVPixelFormatType_32BGRA)))
    }

    func testBlackFrameFindsNothing() {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer)!, 0, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        XCTAssertNil(BarDetector.detect(in: buffer))
    }

    func testIgnoresLogoOnBlack() {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        let p = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        memset(p, 0, CVPixelBufferGetDataSize(buffer))
        for row in 40..<140 {
            for col in 100..<220 {
                let i = row * rowBytes + col * 4
                p[i] = 255; p[i + 1] = 255; p[i + 2] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        XCTAssertNil(BarDetector.detect(in: buffer))
    }

    func testCropsInOnlyAfterTheBarsHold() {
        let detector = BarDetector()
        let frame = pillarboxed(kCVPixelFormatType_32BGRA)
        for _ in 0..<(15 * 5) { detector.offer(frame) }
        XCTAssertEqual(detector.content, BarDetector.full)
        for _ in 0..<15 { detector.offer(frame) }
        XCTAssertEqual(detector.content.minX, 0.125, accuracy: 0.01)
        detector.setEnabled(false)
        XCTAssertEqual(detector.content, BarDetector.full)
    }
}
