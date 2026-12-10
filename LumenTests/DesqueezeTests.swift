import CoreGraphics
import XCTest
@testable import Lumen

final class DesqueezeTests: XCTestCase {
    let hd = CGSize(width: 1920, height: 1080)
    let ipad = CGSize(width: 2732, height: 2048)

    func testTwoTimesWidensAndLetterboxes() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(desqueeze: 2))
        XCTAssertEqual(p.dest.width, 2732)
        XCTAssertEqual(p.dest.height, 768)
        XCTAssertEqual(p.dest.minY, 640)
        XCTAssertEqual(p.uv, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testOneThirtyThreeTurnsFourThreeIntoWidescreen() {
        let p = Placement.compute(source: CGSize(width: 1440, height: 1080), container: ipad, mode: .fit, framing: Framing(desqueeze: 1.33))
        XCTAssertEqual(p.dest.width / p.dest.height, 4.0 / 3.0 * 1.33, accuracy: 0.002)
        XCTAssertEqual(p.dest.width, 2732)
        XCTAssertEqual(p.dest.midY, ipad.height / 2, accuracy: 1)
    }

    func testEveryFactorStretchesOnlyHorizontally() {
        for squeeze in Desqueeze.allCases {
            let p = Placement.compute(source: CGSize(width: 1440, height: 1080), container: CGSize(width: 4000, height: 1000),
                                      mode: .fit, framing: Framing(desqueeze: squeeze.factor))
            XCTAssertEqual(p.dest.height, 1000)
            XCTAssertEqual(p.dest.width, (1000 * 4 / 3 * squeeze.factor).rounded(), accuracy: 0.5, squeeze.label)
        }
    }

    func testOffChangesNothing() {
        for mode in ScaleMode.allCases {
            XCTAssertEqual(Placement.compute(source: hd, container: ipad, mode: mode, framing: Framing(desqueeze: Desqueeze.off.factor)),
                           Placement.compute(source: hd, container: ipad, mode: mode))
        }
    }

    func testStacksWithAspectOverride() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(aspect: 4.0 / 3.0, desqueeze: 2))
        XCTAssertEqual(p.dest.width / p.dest.height, 8.0 / 3.0, accuracy: 0.002)
    }

    func testFillCropsTheSidesOfTheWiderPicture() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fill, framing: Framing(desqueeze: 2))
        XCTAssertEqual(p.dest, CGRect(origin: .zero, size: ipad))
        XCTAssertEqual(p.uv.height, 1, accuracy: 1e-9)
        XCTAssertEqual(p.uv.width, (2732.0 / 2048.0) / (3840.0 / 1080.0), accuracy: 1e-9)
        XCTAssertEqual(p.uv.midX, 0.5, accuracy: 1e-9)
    }

    func testPixelPerfectKeepsTheStretchedShape() {
        let p = Placement.compute(source: CGSize(width: 640, height: 480), container: ipad, mode: .integer, framing: Framing(desqueeze: 2))
        XCTAssertEqual(p.dest.size, CGSize(width: 2560, height: 960))
    }

    func testStretchIgnoresDesqueeze() {
        let p = Placement.compute(source: hd, container: ipad, mode: .stretch, framing: Framing(desqueeze: 2))
        XCTAssertEqual(p.dest, CGRect(origin: .zero, size: ipad))
    }

    func testZoomedDesqueezedPictureKeepsItsShape() {
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: Framing(desqueeze: 2, zoom: 2))
        XCTAssertEqual(p.dest.width, 2732)
        XCTAssertEqual(p.dest.height, 1536)
        XCTAssertEqual(p.uv.width, 0.5, accuracy: 1e-6)
        XCTAssertEqual(p.uv.height, 1, accuracy: 1e-6)
    }

    func testRenderConfigPassesTheFactorToFraming() {
        var config = RenderConfig()
        config.look.camera.desqueeze = .x180
        XCTAssertEqual(config.framing.desqueeze, 1.8)
    }

    // MARK: Picture rect for guides

    func testPictureRectMatchesDestWithoutZoom() {
        let framing = Framing(desqueeze: 2)
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: framing)
        XCTAssertEqual(Placement.pictureRect(source: hd, container: ipad, mode: .fit, framing: framing), p.dest)
    }

    func testPictureRectExtendsPastTheScreenWhenZoomed() {
        let r = Placement.pictureRect(source: hd, container: ipad, mode: .fit, framing: Framing(zoom: 2))
        XCTAssertEqual(r.width, 2732 * 2, accuracy: 1e-6)
        XCTAssertEqual(r.height, 1537 * 2, accuracy: 1e-6)
        XCTAssertEqual(r.midX, ipad.width / 2, accuracy: 1)
        XCTAssertEqual(r.midY, ipad.height / 2, accuracy: 1)
    }

    func testPictureRectCoversTheWholeFilledPicture() {
        let r = Placement.pictureRect(source: hd, container: ipad, mode: .fill)
        XCTAssertEqual(r.height, 2048, accuracy: 1e-6)
        XCTAssertEqual(r.width, 2048 * 1920 / 1080, accuracy: 1e-6)
        XCTAssertEqual(r.midX, ipad.width / 2, accuracy: 1e-6)
    }

    func testPictureRectFollowsCropAndBars() {
        var framing = Framing(crop: 0.1)
        framing.content = CGRect(x: 0.125, y: 0, width: 0.75, height: 1)
        let p = Placement.compute(source: hd, container: ipad, mode: .fit, framing: framing)
        let r = Placement.pictureRect(source: hd, container: ipad, mode: .fit, framing: framing)
        XCTAssertEqual(r.minX, p.dest.minX, accuracy: 1e-6)
        XCTAssertEqual(r.minY, p.dest.minY, accuracy: 1e-6)
        XCTAssertEqual(r.width, p.dest.width, accuracy: 1e-6)
        XCTAssertEqual(r.height, p.dest.height, accuracy: 1e-6)
    }

    func testPictureRectIsNullWithoutASource() {
        XCTAssertTrue(Placement.pictureRect(source: .zero, container: ipad, mode: .fit).isNull)
    }
}
