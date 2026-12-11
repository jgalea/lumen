import MetalKit
import SwiftUI

#if canImport(UIKit)
struct VideoView: UIViewRepresentable {
    let renderer: Renderer
    let config: RenderConfig
    var suspended = false

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        renderer.configure(view)
        renderer.drive(view)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        renderer.config = config
        renderer.suspended = suspended
    }
}
#else
struct VideoView: NSViewRepresentable {
    let renderer: Renderer
    let config: RenderConfig
    var suspended = false

    func makeNSView(context: Context) -> PassThroughMTKView {
        let view = PassThroughMTKView()
        renderer.configure(view)
        renderer.drive(view)
        return view
    }

    func updateNSView(_ view: PassThroughMTKView, context: Context) {
        renderer.config = config
        renderer.suspended = suspended
    }

    /// Lets clicks, drags and pinches through to the SwiftUI gestures around the picture.
    final class PassThroughMTKView: MTKView {
        private var observers: [NSObjectProtocol] = []

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification, NSWindow.didChangeScreenNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.fitDrawableCount() }
                })
            }
            fitDrawableCount()
        }

        private func fitDrawableCount() {
            guard let layer = layer as? CAMetalLayer, let window else { return }
            layer.maximumDrawableCount = FramePacer.drawableCount(fullScreen: window.styleMask.contains(.fullScreen),
                                                                 refreshRate: window.screen?.maximumFramesPerSecond ?? 60)
        }
    }
}
#endif

enum Screen {
    /// How far past standard white the main screen can go: 1 without HDR, more on an XDR or HDR display.
    @MainActor static var maxLuminance: Float {
        #if canImport(UIKit)
        let screen = (UIApplication.shared.connectedScenes.first { $0.session.role == .windowApplication } as? UIWindowScene)?.screen
        return Float(max(1, screen?.potentialEDRHeadroom ?? 1))
        #else
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        return Float(max(1, screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1))
        #endif
    }
}
