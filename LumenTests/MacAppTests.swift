#if os(macOS)
import AppKit
import XCTest
@testable import Lumen

@MainActor
final class MacAppTests: XCTestCase {
    func testQuittingWhileRecordingSavesBeforeQuitting() async {
        let delegate = AppDelegate()
        var steps: [String] = []
        let replied = expectation(description: "quit goes ahead")
        delegate.finishRecording = { steps.append("saved") }
        delegate.replyToTerminate = { steps.append("quit \($0)"); replied.fulfill() }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        await fulfillment(of: [replied], timeout: 2)
        XCTAssertEqual(steps, ["saved", "quit true"])
        XCTAssertNil(delegate.finishRecording)
    }

    func testQuittingWithoutARecordingIsImmediate() {
        let delegate = AppDelegate()
        delegate.replyToTerminate = { _ in XCTFail("nothing to wait for") }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
    }

    func testDraggingThePictureMovesTheWindowOnlyWhenNotZoomed() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 270), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let probe = WindowControl.Probe()
        window.contentView?.addSubview(probe)
        for zoomed in [false, true, false] {
            probe.wanted = WindowControl(aspect: CGSize(width: 16, height: 9), floating: false, chromeVisible: true, zoomed: zoomed)
            probe.apply()
            XCTAssertEqual(window.isMovableByWindowBackground, !zoomed, "zoomed \(zoomed)")
        }
    }
}
#endif
