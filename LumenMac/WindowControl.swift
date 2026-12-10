import AppKit
import SwiftUI

/// Shapes the window around the picture: it keeps the picture's aspect while resized, floats above other apps
/// on request, and hides its close, minimise and zoom buttons along with the controls. Dragging the picture
/// moves the window, except while zoomed in, when the drag pans.
struct WindowControl: NSViewRepresentable {
    let aspect: CGSize
    let floating: Bool
    let chromeVisible: Bool
    let zoomed: Bool

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        view.wanted = self
        view.apply()
    }

    final class Probe: NSView {
        var wanted: WindowControl?
        private var appliedAspect: CGSize?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func apply() {
            guard let window, let wanted else { return }
            window.isMovableByWindowBackground = !wanted.zoomed
            window.backgroundColor = .black
            window.level = wanted.floating ? .floating : .normal
            for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(kind)?.animator().alphaValue = wanted.chromeVisible ? 1 : 0
            }
            // Full screen fills the display whatever the shape; the new shape applies once the window comes back.
            guard wanted.aspect != appliedAspect, wanted.aspect.width > 0, wanted.aspect.height > 0,
                  !window.styleMask.contains(.fullScreen) else { return }
            appliedAspect = wanted.aspect
            window.contentAspectRatio = wanted.aspect
            fit(window, to: wanted.aspect)
        }

        /// Keeps the window's width and top edge and changes its height to match the picture.
        /// A shape too tall for the screen narrows the window instead.
        private func fit(_ window: NSWindow, to aspect: CGSize) {
            let current = window.contentRect(forFrameRect: window.frame)
            var size = CGSize(width: current.width, height: (current.width * aspect.height / aspect.width).rounded())
            if let screen = window.screen {
                let room = window.contentRect(forFrameRect: screen.visibleFrame).height
                if size.height > room { size = CGSize(width: (room * aspect.width / aspect.height).rounded(), height: room) }
            }
            guard abs(size.height - current.height) > 1 || abs(size.width - current.width) > 1 else { return }
            let content = CGRect(x: current.minX, y: current.maxY - size.height, width: size.width, height: size.height)
            window.setFrame(window.frameRect(forContentRect: content), display: true, animate: window.isVisible)
        }
    }
}
