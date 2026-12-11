import XCTest
@testable import Lumen

final class LuminanceScaleTests: XCTestCase {
    func testNormalSitsInTheMiddleWithHeadroom() {
        XCTAssertEqual(LuminanceScale.position(for: 1, maximum: 16), 0.5, accuracy: 0.001)
        XCTAssertEqual(LuminanceScale.luminance(at: 0.5, maximum: 16), 1, accuracy: 0.001)
    }

    func testFullRangeIsReachable() {
        XCTAssertEqual(LuminanceScale.luminance(at: 0, maximum: 16), 0.05, accuracy: 0.001)
        XCTAssertEqual(LuminanceScale.luminance(at: 1, maximum: 16), 16, accuracy: 0.001)
    }

    func testWithoutHeadroomNormalIsTheEnd() {
        XCTAssertEqual(LuminanceScale.position(for: 1, maximum: 1), 1, accuracy: 0.001)
        XCTAssertEqual(LuminanceScale.luminance(at: 1, maximum: 1), 1, accuracy: 0.001)
    }

    func testRoundTrip() {
        for l: Float in [0.05, 0.3, 1, 2.5, 16] {
            let p = LuminanceScale.position(for: l, maximum: 16)
            XCTAssertEqual(LuminanceScale.luminance(at: p, maximum: 16), l, accuracy: 0.001)
        }
    }
}
