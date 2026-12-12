import SwiftUI
import XCTest
@testable import Lumen

/// Split View and Slide Over can make Lumen's window as narrow as 320 points.
@MainActor
final class ControlsBarLayoutTests: XCTestCase {
    func testControlsFitEveryWindowWidth() throws {
        let capture = CaptureManager()
        let settings = DisplaySettings()
        let pip = PictureInPicture(frames: capture.frames)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first { $0.session.role == .windowApplication } as? UIWindowScene)

        for (width, isPro) in [320.0, 375, 507, 694, 1024, 1366].flatMap({ [($0, false), ($0, true)] }) {
            let bar = ControlsBar(capture: capture, settings: settings, audio: AudioPassthrough(), isRecording: false, isFrozen: false, pip: pip,
                                  onSnapshot: {}, onRecord: {}, onFreeze: {}, onPictureInPicture: {}, onSettings: {})
            let host = UIHostingController(rootView: bar.background(Color(white: 0.25)).environment(Store(forcePro: isPro)))
            host.overrideUserInterfaceStyle = .dark
            let fitting = host.sizeThatFits(in: CGSize(width: width, height: 400))
            XCTAssertLessThanOrEqual(fitting.width, width, "controls overflow a \(Int(width))-point window, Pro \(isPro)")

            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: width, height: 400)
            window.rootViewController = host
            window.isHidden = false
            host.view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "controls-\(Int(width))\(isPro ? "-pro" : "")"
            attachment.lifetime = .keepAlways
            add(attachment)
            window.isHidden = true
        }
    }
}
