import MetalKit
import SwiftUI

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
