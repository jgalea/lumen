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
            .environmentObject(delegate)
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

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    nonisolated static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// Set while recording: ends the recording and saves it to Movies/Lumen.
    var finishRecording: (() async -> Void)?
    /// Lets quitting go ahead once the recording is saved. Tests swap it so they don't quit the test host.
    var replyToTerminate: (Bool) -> Void = { NSApp.reply(toApplicationShouldTerminate: $0) }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Unit tests run inside the app: keep it from taking focus or opening the camera.
        if Self.isTesting { NSApp.setActivationPolicy(.prohibited) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// Cmd-Q, and closing the last window, end up here; a recording in progress is saved before Lumen quits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let finishRecording else { return .terminateNow }
        self.finishRecording = nil
        Task {
            await finishRecording()
            replyToTerminate(true)
        }
        return .terminateLater
    }
}
