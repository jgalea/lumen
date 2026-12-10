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
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
