import SwiftUI
import XCTest
@testable import Lumen

@MainActor
final class RecordingSettingsLayoutTests: XCTestCase {
    func testRecordingSettingsRender() throws {
        for (width, isPro) in [(320.0, true), (520, true), (520, false)] {
            let suite = "RecordingSettingsLayoutTests.\(UUID().uuidString)"
            let settings = DisplaySettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
            defer { UserDefaults().removePersistentDomain(forName: suite) }
            settings.look = SavedLook.builtIn[4].look
            let view = Form {
                RecordingSettingsSection(settings: settings, mode: VideoMode(width: 1920, height: 1080, fps: 60))
            }
            .formStyle(.grouped)
            .environment(Store(forcePro: isPro))
            .preferredColorScheme(.dark)
            try render(view, size: CGSize(width: width, height: 340), name: "recording-settings-\(Int(width))\(isPro ? "-pro" : "")")
        }
    }

    /// Draws the view offscreen and keeps the image with the test results, and in the app's temporary folder.
    private func render(_ view: some View, size: CGSize, name: String) throws {
        #if os(macOS)
        let host = NSHostingView(rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        #else
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first { $0.session.role == .windowApplication } as? UIWindowScene)
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let png = try XCTUnwrap(image.pngData())
        #endif
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try png.write(to: FileManager.default.temporaryDirectory.appending(path: "lumen-\(name).png"))
    }
}
