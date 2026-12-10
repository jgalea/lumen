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
