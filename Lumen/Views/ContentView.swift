import SwiftUI

struct ContentView: View {
    @State private var settings = DisplaySettings()
    @State private var capture: CaptureManager
    @State private var audio = AudioPassthrough()
    @State private var renderer: Renderer?
    @State private var controlsVisible = true
    @State private var showSettings = false
    @State private var toast: String?
    @State private var hideTask: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let capture = CaptureManager()
        _capture = State(initialValue: capture)
        _renderer = State(initialValue: Renderer(frames: capture.frames))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let renderer {
                VideoView(renderer: renderer, config: renderConfig)
                    .ignoresSafeArea()
            }

            if capture.status != .running && capture.status != .demo {
                EmptyStateView(status: capture.status, startDemo: { capture.demoEnabled = true })
            }

            if controlsVisible || settings.keepControlsVisible {
                ControlsBar(capture: capture, settings: settings,
                            onSnapshot: snapshot, onSettings: { showSettings = true })
                    .transition(.opacity)
            }

            if let toast {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 40)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { toggleControls() }
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings, capture: capture,
                         upscaleSupported: renderer?.upscaleSupported ?? false,
                         maxLuminance: maxLuminance)
        }
        .task {
            applyLaunchPreset()
            await capture.start()
            await syncAudio()
            scheduleHide()
        }
        .onChange(of: settings.audioEnabled) { Task { await syncAudio() } }
        .onChange(of: settings.volume) { audio.volume = settings.volume }
        .onChange(of: capture.status) { Task { await syncAudio() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await capture.start(); await syncAudio() } }
            else if phase == .background { audio.stop() }
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: toast)
    }

    private var renderConfig: RenderConfig {
        RenderConfig(scaleMode: settings.scaleMode, sharpPixels: settings.sharpPixels, upscale: settings.upscale,
                     luminance: min(settings.luminance, maxLuminance), picture: settings.picture, retro: settings.retro)
    }

    private var maxLuminance: Float {
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen
        return Float(max(1, screen?.potentialEDRHeadroom ?? 1))
    }

    private func toggleControls() {
        controlsVisible.toggle()
        if controlsVisible { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, !showSettings { controlsVisible = false }
        }
    }

    private func snapshot() {
        Task {
            do {
                try await Snapshot.save(capture.frames.latest().0)
                show("Saved to Photos")
            } catch Snapshot.Failure.denied {
                show("Allow Photos access in Settings to save screenshots")
            } catch {
                show("No picture to save")
            }
        }
    }

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toast == message { toast = nil }
        }
    }

    private func syncAudio() async {
        let wanted = settings.audioEnabled && capture.status == .running
        if wanted {
            audio.volume = settings.volume
            await audio.start()
        } else {
            audio.stop()
        }
    }

    /// Launch arguments for testing without a capture card, e.g. `-LumenDemo YES -LumenPreset retro`.
    private func applyLaunchPreset() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "LumenDemo") { capture.demoEnabled = true }
        switch defaults.string(forKey: "LumenPreset") {
        case "retro": settings.retro.enabled = true; settings.scaleMode = .integer
        case "picture": settings.picture = PictureAdjustment(brightness: 0.05, contrast: 1.3, saturation: 0, hue: 0, gamma: 1)
        case "dim": settings.luminance = 0.3
        case "fill": settings.scaleMode = .fill
        case "neutral": settings.retro.enabled = false; settings.picture = .neutral; settings.luminance = 1; settings.scaleMode = .fit
        default: break
        }
        if defaults.bool(forKey: "LumenShowSettings") { showSettings = true }
    }
}
