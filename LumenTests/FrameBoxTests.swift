import CoreVideo
import os
import XCTest
@testable import Lumen

final class FrameBoxTests: XCTestCase {
    private final class Owner {}

    func testEveryScreenHearsAboutEachFrameUntilItLetsGo() throws {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &made)
        let buffer = try XCTUnwrap(made)

        let frames = FrameBox()
        let counts = OSAllocatedUnfairLock(initialState: (main: 0, external: 0))
        let main = Owner(), external = Owner()
        frames.setObserver({ counts.withLock { $0.main += 1 } }, for: main)
        frames.setObserver({ counts.withLock { $0.external += 1 } }, for: external)

        frames.put(buffer, time: .zero)
        frames.put(buffer, time: .zero)
        frames.setObserver(nil, for: external)
        frames.put(buffer, time: .zero)

        let result = counts.withLock { $0 }
        XCTAssertEqual(result.main, 3)
        XCTAssertEqual(result.external, 2)
    }
}
