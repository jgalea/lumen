import SwiftUI

@main
struct LumenMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store = Store()
    @State private var settings = DisplaySettings()
    @State private var capture = CaptureManager()

    var body: some Scene {
        Window("Lumen", id: "main") {
            Group {
                if AppDelegate.isTesting {
                    Color.black
                } else {
                    ContentView(settings: settings, capture: capture)
                }
            }
            .environment(store)
            .preferredColorScheme(.dark)
            .frame(minWidth: 480, minHeight: 270)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 540)
        .commands { MonitorCommands(settings: settings, capture: capture, store: store) }

        Settings {
            SettingsView(settings: settings, capture: capture, upscaleSupported: Renderer.upscaleAvailable, maxLuminance: Screen.maxLuminance)
                .environment(store)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Unit tests run inside the app: keep it from taking focus or opening the camera.
        if Self.isTesting { NSApp.setActivationPolicy(.prohibited) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
