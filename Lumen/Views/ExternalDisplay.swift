import Observation
import SwiftUI
import UIKit

/// The live picture and its look, handed from the iPad's window to a connected display. The controls stay on the iPad.
@Observable
@MainActor
final class ExternalDisplay {
    static let shared = ExternalDisplay()

    var frames: FrameBox?
    var config = RenderConfig()
    var isLive = false
    var isPro = false
    fileprivate(set) var isConnected = false
}

/// Shows the picture full screen on a display connected by cable or AirPlay, when it's used as a separate screen.
final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private let screen = ExternalScreen()

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let headroom = Float(max(1, scene.screen.potentialEDRHeadroom))
        screen.inBackground = scene.activationState == .background
        let host = UIHostingController(rootView: ExternalDisplayView(display: .shared, screen: screen, maxLuminance: headroom))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        ExternalDisplay.shared.isConnected = true
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        screen.inBackground = false
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        screen.inBackground = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        ExternalDisplay.shared.isConnected = false
    }
}

/// SwiftUI's scenePhase isn't filled in for a window hosted in a UIKit scene, so the delegate reports it here.
@Observable
@MainActor
final class ExternalScreen {
    var inBackground = false
}

struct ExternalDisplayView: View {
    let display: ExternalDisplay
    let screen: ExternalScreen
    let maxLuminance: Float
    @State private var renderer: Renderer?

    var body: some View {
        ZStack {
            Color.black
            if !display.isPro {
                Text("Lumen Pro shows the picture on this display.")
                    .font(.title2)
                    .foregroundStyle(.secondary)
            } else if display.isLive, let renderer {
                VideoView(renderer: renderer, config: config, suspended: screen.inBackground)
            }
        }
        .ignoresSafeArea()
        .persistentSystemOverlays(.hidden)
        .onChange(of: display.frames.map(ObjectIdentifier.init), initial: true) {
            renderer = display.frames.flatMap(Renderer.init(frames:))
        }
    }

    /// Dimming and HDR boost are relative to each screen, so the boost is capped at this display's own headroom.
    /// The second screen gets the LUT and de-squeeze but none of the overlays, like a monitor's clean output.
    private var config: RenderConfig {
        var config = display.config
        config.luminance = min(config.luminance, maxLuminance)
        config.camera = config.camera.cleanFeed
        return config
    }
}

/// From iOS 27 a connected display only gets a scene once the app registers for one from its main interface.
/// Earlier versions use the external display scene configuration in Info.plist.
struct ExternalDisplayAccessory: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController {
        private var registration: AnyObject?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.isUserInteractionEnabled = false
            if #available(iOS 27, *) {
                let configuration = UISceneConfiguration(name: "External Display", sessionRole: .windowExternalDisplayNonInteractive)
                configuration.delegateClass = ExternalDisplaySceneDelegate.self
                registration = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
            }
        }
    }
}
