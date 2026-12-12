#if os(macOS)
import SwiftUI
import XCTest
@testable import Lumen

/// The Mac window can be as narrow as 480 points; the controls and the settings must still fit.
@MainActor
final class MacLayoutTests: XCTestCase {
    func testControlsFitEveryWindowWidth() {
        let capture = CaptureManager()
        let settings = DisplaySettings(defaults: UserDefaults(suiteName: "MacLayoutTests")!)
        for (width, isPro) in [480.0, 640, 960, 1440].flatMap({ [($0, false), ($0, true)] }) {
            let bar = ControlsBar(capture: capture, settings: settings, audio: AudioPassthrough(), isRecording: false, isFrozen: false,
                                  isFloating: false, onSnapshot: {}, onRecord: {}, onFreeze: {}, onFloat: {}, onSettings: {})
            let host = NSHostingController(rootView: bar.environment(Store(forcePro: isPro)))
            let fitting = host.sizeThatFits(in: CGSize(width: width, height: 400))
            XCTAssertLessThanOrEqual(fitting.width, width, "controls overflow a \(Int(width))-point window, Pro \(isPro)")
            snapshot(bar.background(Color(white: 0.25)).environment(Store(forcePro: isPro)),
                     size: CGSize(width: width, height: 300), name: "controls-\(Int(width))\(isPro ? "-pro" : "")")
        }
    }

    func testSettingsAndPaywallRender() {
        let capture = CaptureManager()
        let settings = DisplaySettings(defaults: UserDefaults(suiteName: "MacLayoutTests")!)
        let store = Store(forcePro: false)
        snapshot(SettingsView(settings: settings, capture: capture, upscaleSupported: true, maxLuminance: 2).environment(store),
                 size: CGSize(width: 520, height: 1400), name: "settings")
        snapshot(NavigationStack { PaywallView(feature: .pictureInPicture) }.environment(store),
                 size: CGSize(width: 480, height: 600), name: "paywall")
    }

    /// Draws the view offscreen and keeps the image with the test results, and in the app's temporary folder.
    private func snapshot(_ view: some View, size: CGSize, name: String) {
        let host = NSHostingView(rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor)).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return XCTFail("no bitmap for \(name)") }
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = rep.representation(using: .png, properties: [:])
        let attachment = XCTAttachment(data: png ?? Data(), uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? png?.write(to: FileManager.default.temporaryDirectory.appending(path: "lumen-\(name).png"))
    }
}
#endif
