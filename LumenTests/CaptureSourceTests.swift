import XCTest
@testable import Lumen

final class CaptureSourceTests: XCTestCase {
    private func source(_ id: String, external: Bool = true, virtual: Bool = false) -> CaptureSource {
        CaptureSource(id: id, name: id, modelID: "", isExternal: external, isVirtual: virtual)
    }

    func testCardIsPickedOverBuiltInAndVirtualCameras() {
        let sources = [source("FaceTime", external: false), source("EOS Webcam", virtual: true), source("Hagibis")]
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: nil)?.id, "Hagibis")
    }

    func testBuiltInCameraWaitsToBePicked() {
        let sources = [source("FaceTime", external: false), source("EOS Webcam", virtual: true)]
        XCTAssertNil(CaptureManager.choose(from: sources, picked: nil))
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: "FaceTime")?.id, "FaceTime")
    }

    func testPickedCameraThatWentAwayFallsBackToTheCard() {
        let sources = [source("FaceTime", external: false), source("Hagibis")]
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: "Unplugged card")?.id, "Hagibis")
    }

    func testShowingCardStaysWhenAnotherCameraIsPluggedIn() {
        let sources = [source("Elgato"), source("Hagibis")]
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: nil)?.id, "Elgato")
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: nil, current: "Hagibis")?.id, "Hagibis")
    }

    func testPickedCameraWinsOverTheOneShowing() {
        let sources = [source("Elgato"), source("Hagibis")]
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: "Elgato", current: "Hagibis")?.id, "Elgato")
    }

    func testUnpluggedCurrentCameraFallsBackToTheCard() {
        let sources = [source("FaceTime", external: false), source("Hagibis")]
        XCTAssertEqual(CaptureManager.choose(from: sources, picked: nil, current: "Unplugged card")?.id, "Hagibis")
    }

    #if os(macOS)
    func testCardAudioIsMatchedOnItsUSBIDs() {
        XCTAssertEqual(AudioPassthrough.usbIDs(inModelID: "UVC Camera VendorID_1452 ProductID_4372"), ":05AC:1114")
        XCTAssertNil(AudioPassthrough.usbIDs(inModelID: "MacBook Pro Camera"))
    }
    #endif
}

final class CaptureHotPlugTests: XCTestCase {
    private func card(_ id: String) -> CaptureSource {
        CaptureSource(id: id, name: id, modelID: "", isExternal: true, isVirtual: false)
    }

    func testFirstCardIsPickedOnLaunch() {
        XCTAssertEqual(CaptureManager.choose(from: [card("A"), card("B")], picked: nil)?.id, "A")
    }

    func testRememberedCardIsPreferredOnReconnect() {
        XCTAssertEqual(CaptureManager.choose(from: [card("A"), card("B")], picked: "B", current: "A")?.id, "B")
        XCTAssertEqual(CaptureManager.choose(from: [card("A")], picked: "B", current: "A")?.id, "A")
        XCTAssertEqual(CaptureManager.choose(from: [card("A"), card("B")], picked: "B", current: "A")?.id, "B")
    }

    func testNewCardAppearsWithoutTakingTheShowingOne() {
        let before = [card("A")]
        let after = [card("A"), card("B")]
        XCTAssertEqual(CaptureManager.choose(from: before, picked: nil)?.id, "A")
        XCTAssertEqual(CaptureManager.choose(from: after, picked: nil, current: "A")?.id, "A")
    }

    func testUnpluggingTheActiveCardFallsBackToAnother() {
        XCTAssertEqual(CaptureManager.choose(from: [card("B")], picked: "A", current: "A")?.id, "B")
    }

    func testUnpluggingTheLastCardLeavesNothing() {
        XCTAssertNil(CaptureManager.choose(from: [], picked: "A", current: "A"))
    }

    func testUnpluggingAnInactiveCardKeepsTheActiveOne() {
        XCTAssertEqual(CaptureManager.choose(from: [card("A")], picked: "A", current: "A")?.id, "A")
        XCTAssertEqual(CaptureManager.choose(from: [card("A")], picked: nil, current: "A")?.id, "A")
    }

    func testMenuNeedsMoreThanOneSource() {
        XCTAssertFalse(SourcePicker.isChoosable([]))
        XCTAssertFalse(SourcePicker.isChoosable([card("A")]))
        XCTAssertTrue(SourcePicker.isChoosable([card("A"), card("B")]))
    }
}
