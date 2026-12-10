import SwiftUI

struct ContentView: View {
    @State private var settings = DisplaySettings()
    @State private var capture: CaptureManager
    @State private var audio = AudioPassthrough()
    @State private var renderer: Renderer?
    @State private var pip: PictureInPicture
    @State private var controlsVisible = true
    @State private var showSettings = false
    @State private var paywall: ProFeature?
    @State private var toast: String?
    @State private var hideTask: Task<Void, Never>?
    @State private var flash = false

    @State private var zoom: CGFloat = 1
    @State private var pan: CGPoint = .zero
    @State private var zoomStart: CGFloat?
    @State private var panStart: CGPoint?
    @State private var screenSize: CGSize = .zero
    @State private var frozen = false

    @State private var recorder: Recorder?
    @State private var recordingSince: Date?
    @State private var stats: Stats?
    @State private var noSignal = false
    @State private var wasBackgrounded = false
    @State private var barContent = BarDetector.full

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(Store.self) private var store
    private let external = ExternalDisplay.shared

    init() {
        let capture = CaptureManager()
        _capture = State(initialValue: capture)
        _renderer = State(initialValue: Renderer(frames: capture.frames))
        _pip = State(initialValue: PictureInPicture(frames: capture.frames))
    }

    private var isLive: Bool { capture.status == .running || capture.status == .demo }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // While the picture floats, the system draws its own "playing in Picture in Picture" placeholder in this layer.
            if PictureInPicture.isSupported {
                PictureInPictureLayerView(pip: pip)
                    .ignoresSafeArea()
            }

            if let renderer {
                VideoView(renderer: renderer, config: renderConfig, suspended: pip.isActive || scenePhase == .background)
                    .ignoresSafeArea()
                    .opacity(pip.isActive ? 0 : 1)
            }

            if isLive, !pip.isActive, camera.guides || camera.waveform {
                CameraOverlay(tools: camera, picture: pictureRect)
                    .ignoresSafeArea()
            }

            if !isLive {
                EmptyStateView(status: capture.status, startDemo: { capture.demoEnabled = true })
            }

            if noSignal {
                NoSignalView().transition(.opacity)
            }

            if flash {
                Color.white.opacity(0.5).ignoresSafeArea().allowsHitTesting(false)
            }

            StatusBadges(recordingSince: recordingSince, frozen: frozen, zoom: zoom, gameMode: settings.gameMode,
                         external: external.isConnected, stats: settings.showStats ? stats : nil)

            if controlsVisible || settings.keepControlsVisible {
                ControlsBar(capture: capture, settings: settings, audioLevel: audio.level,
                            isRecording: recorder != nil, isFrozen: frozen, pip: pip,
                            onSnapshot: snapshot, onRecord: toggleRecording,
                            onFreeze: toggleFreeze, onPictureInPicture: togglePictureInPicture,
                            onSettings: { showSettings = true })
                    .transition(.opacity)
            }

            if let toast {
                Text(toast)
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 96)
                    .transition(.opacity)
            }

            if !showSettings {
                KeyboardShortcuts(actions: shortcutActions)
            }
        }
        .background {
            // Measured full-screen, like the video, so pan limits match what the renderer draws.
            GeometryReader { g in
                Color.clear
                    .onAppear { screenSize = g.size }
                    .onChange(of: g.size) { screenSize = g.size }
            }
            .ignoresSafeArea()
        }
        .background { ExternalDisplayAccessory().frame(width: 0, height: 0) }
        .contentShape(Rectangle())
        // Only listen for double-taps while zoomed, so a single tap isn't held back waiting for a second one.
        .gesture(TapGesture(count: 2).onEnded { resetZoom() }, including: zoom > 1 ? .all : .subviews)
        .onTapGesture { toggleControls() }
        .gesture(magnify().simultaneously(with: drag()))
        .sheet(isPresented: $showSettings) {
            SettingsView(settings: settings, capture: capture,
                         upscaleSupported: renderer?.upscaleSupported ?? false,
                         maxLuminance: maxLuminance)
        }
        .paywall($paywall)
        .task {
            await store.start()
            applyLaunchOptions()
            await capture.start()
            await syncAudio()
            scheduleHide()
        }
        .task(id: settings.showStats) { await pollStats() }
        .task { await watchSignal() }
        .onAppear {
            external.frames = capture.frames
            renderer?.onLUTFailure = { name in settings.lutFailure = name }
        }
        .onChange(of: settings.lutFailure) {
            if let name = settings.lutFailure { show(LUTStore.failureMessage(for: name)) }
        }
        .onChange(of: renderConfig, initial: true) { external.config = renderConfig }
        .onChange(of: isLive, initial: true) { external.isLive = isLive }
        .onChange(of: store.isPro, initial: true) {
            external.isPro = store.isPro
            if !store.isPro {
                if pip.isActive { pip.stop() }
                if recorder != nil { stopRecording() }
            }
        }
        .onChange(of: external.isConnected) {
            if external.isConnected, !store.isPro { paywall = .externalDisplay }
        }
        .onChange(of: pip.isActive) {
            audio.holdsSession = pip.isActive
            // Closing the floating window while Lumen is out of sight leaves nothing on screen to play for.
            if !pip.isActive, scenePhase == .background { audio.stop() }
        }
        .onChange(of: settings.audioEnabled) { Task { await syncAudio() } }
        .onChange(of: settings.volume) { audio.volume = settings.volume }
        .onChange(of: wantsUpscale, initial: true) { capture.prefersRGB = wantsUpscale }
        .onChange(of: settings.gameMode, initial: true) { capture.prefersLowLatency = settings.gameMode }
        .onChange(of: effectiveAudioDelay) { audio.delay = effectiveAudioDelay }
        .onChange(of: capture.status) {
            if !isLive {
                if recorder != nil { stopRecording() }
                frozen = false
                resetZoom()
            }
            Task { await syncAudio() }
        }
        .onChange(of: capture.activeMode) {
            // A movie track can't change size, so a new format ends the recording and saves it.
            if recorder != nil { stopRecording() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                // Coming back to Lumen brings the picture home from its floating window. Notification Center,
                // Control Center and system alerts only make Lumen inactive, so they leave PiP alone.
                if wasBackgrounded, pip.isActive { pip.stop() }
                wasBackgrounded = false
                Task { await capture.start(); await syncAudio() }
            } else if phase == .background {
                wasBackgrounded = true
                if recorder != nil { stopRecording() }
                if !pip.isActive { audio.stop() }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: toast)
        .animation(.easeOut(duration: 0.25), value: flash)
        .animation(.easeInOut(duration: 0.25), value: noSignal)
    }

    private var wantsUpscale: Bool { settings.look.upscale && !settings.gameMode }
    private var effectiveAudioDelay: Float { settings.gameMode ? 0 : settings.audioDelay }

    private var renderConfig: RenderConfig {
        var look = settings.look.allowed(isPro: store.isPro)
        look.upscale = wantsUpscale
        return RenderConfig(look: look, camera: camera, luminance: min(settings.luminance, maxLuminance),
                     flipHorizontal: settings.flipHorizontal, flipVertical: settings.flipVertical,
                     zoom: zoom, pan: pan, frozen: frozen)
    }

    private var camera: CameraTools { settings.camera.allowed(isPro: store.isPro) }

    private var maxLuminance: Float {
        let screen = (UIApplication.shared.connectedScenes.first { $0.session.role == .windowApplication } as? UIWindowScene)?.screen
        return Float(max(1, screen?.potentialEDRHeadroom ?? 1))
    }

    private var pictureRect: CGRect {
        var framing = renderConfig.framing
        framing.content = barContent
        return Placement.pictureRect(source: sourceSize, container: screenSize, scale: displayScale, mode: settings.look.scaleMode, framing: framing)
    }

    private var sourceSize: CGSize {
        guard let mode = capture.activeMode else { return .zero }
        return CGSize(width: CGFloat(mode.width), height: CGFloat(mode.height))
    }

    // MARK: Zoom and pan

    private func magnify() -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let start = zoomStart ?? zoom
                zoomStart = start
                zoom = min(max(start * value.magnification, 1), Framing.maxZoom)
                pan = clamp(pan)
            }
            .onEnded { _ in
                zoomStart = nil
                if zoom < 1.05 { resetZoom() }
            }
    }

    private func drag() -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let size = screenSize
                guard zoom > 1, size.width > 0, size.height > 0 else { return }
                let start = panStart ?? pan
                panStart = start
                let moved = CGPoint(x: start.x + value.translation.width / size.width,
                                    y: start.y + value.translation.height / size.height)
                pan = clamp(moved)
            }
            .onEnded { _ in panStart = nil }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        // In drawable pixels, like the renderer, so Pixel Perfect limits match what's drawn.
        let size = CGSize(width: screenSize.width * displayScale, height: screenSize.height * displayScale)
        var framing = renderConfig.framing
        framing.content = capture.frames.bars.content
        framing.zoom = 1
        framing.pan = .zero
        let base = Placement.compute(source: sourceSize, container: size, mode: settings.look.scaleMode, framing: framing)
        return Placement.clampedPan(p, zoom: zoom, dest: base.dest, container: size)
    }

    private func resetZoom() {
        zoom = 1
        pan = .zero
    }

    // MARK: Controls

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

    private func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toast == message { toast = nil }
        }
    }

    /// Opens the paywall when the feature needs Lumen Pro.
    private func unlocked(_ feature: ProFeature) -> Bool {
        if store.isPro { return true }
        paywall = feature
        return false
    }

    private func togglePictureInPicture() {
        if pip.isActive {
            pip.stop()
        } else if unlocked(.pictureInPicture), isLive, pip.isPossible {
            // PiP needs an active playback session before it starts, even with the card's sound muted.
            audio.holdsSession = true
            pip.start()
        }
    }

    private func toggleFreeze() {
        guard isLive else { return }
        frozen.toggle()
    }

    private func snapshot() {
        guard isLive else { return }
        let buffer = frozen ? renderer?.shownBuffer : capture.frames.latest().buffer
        flash = true
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            flash = false
        }
        Task {
            do {
                try await Snapshot.save(buffer)
                show("Screenshot saved to Photos")
            } catch Snapshot.Failure.denied {
                show("Allow Photos access in Settings to save screenshots")
            } catch {
                show("No picture to save")
            }
        }
    }

    // MARK: Recording

    private func toggleRecording() {
        if recorder != nil {
            stopRecording()
        } else if unlocked(.recording) {
            startRecording()
        }
    }

    private func startRecording() {
        guard isLive else { return }
        let r = Recorder(audioFormat: audio.inputFormat)
        capture.frames.setSink { r.appendVideo($0, time: $1) }
        if r.recordsAudio { audio.setSink { r.appendAudio($0, time: $1) } }
        recorder = r
        recordingSince = Date()
    }

    private func stopRecording() {
        guard let r = recorder else { return }
        capture.frames.setSink(nil)
        audio.setSink(nil)
        recorder = nil
        recordingSince = nil
        // Leaving the app stops the recording; ask for time to finish writing and saving before iOS suspends it.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Save recording")
        Task {
            defer {
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
            do {
                let url = try await r.finish()
                try await Recorder.saveToPhotos(url)
                show("Recording saved to Photos")
            } catch Recorder.Failure.denied {
                show("Allow Photos access in Settings to save recordings")
            } catch {
                show("The recording couldn't be saved")
            }
        }
    }

    // MARK: Audio and stats

    private func syncAudio() async {
        let wanted = settings.audioEnabled && capture.status == .running
        if wanted {
            audio.volume = settings.volume
            audio.delay = effectiveAudioDelay
            await audio.start()
        } else {
            audio.stop()
        }
    }

    private func watchSignal() async {
        while !Task.isCancelled {
            var missing = capture.status == .running && !capture.isInterrupted && capture.frames.signal.noPicture()
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-LumenForceNoSignal") { missing = isLive }
            #endif
            if missing != noSignal { noSignal = missing }
            let bars = capture.frames.bars.content
            if bars != barContent { barContent = bars }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    private func pollStats() async {
        guard settings.showStats else {
            stats = nil
            return
        }
        var previous = (counters: capture.frames.counters, presented: renderer?.presented ?? 0, at: Date())
        let droppedAtStart = previous.counters.dropped
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            let now = (counters: capture.frames.counters, presented: renderer?.presented ?? 0, at: Date())
            let seconds = max(0.001, now.at.timeIntervalSince(previous.at))
            stats = Stats(
                inputFPS: Double(now.counters.delivered &- previous.counters.delivered) / seconds,
                outputFPS: Double(now.presented &- previous.presented) / seconds,
                dropped: now.counters.dropped &- droppedAtStart,
                latencyMS: renderer?.latency.map { $0 * 1000 },
                appLatencyMS: renderer?.appLatency.map { $0 * 1000 })
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "LumenLogStats"), let stats {
                print("LUMENSTATUS \(capture.status) device=\(capture.deviceName ?? "none") interrupted=\(capture.isInterrupted)")
                print(String(format: "LUMENSTATS %@ in %.0f out %.0f dropped %llu delay %.1f lumen %.2f",
                             capture.activeMode?.label ?? "-", stats.inputFPS, stats.outputFPS, stats.dropped,
                             stats.latencyMS ?? -1, stats.appLatencyMS ?? -1))
            }
            #endif
            previous = now
        }
    }

    // MARK: Keyboard

    private var shortcutActions: KeyboardShortcuts.Actions {
        KeyboardShortcuts.Actions(
            snapshot: snapshot,
            record: toggleRecording,
            freeze: toggleFreeze,
            mute: { settings.audioEnabled.toggle() },
            cycleScale: {
                settings.cycleScaleMode()
                show(settings.look.scaleMode.label)
            },
            toggleStats: { settings.showStats.toggle() },
            toggleGameMode: {
                settings.gameMode.toggle()
                show(settings.gameMode ? "Game Mode on" : "Game Mode off")
            },
            resetZoom: resetZoom,
            pictureInPicture: togglePictureInPicture,
            brighter: { settings.luminance = min(settings.luminance + 0.05, maxLuminance) },
            dimmer: { settings.luminance = max(settings.luminance - 0.05, 0.05) },
            settings: { showSettings = true })
    }

    // MARK: Launch options

    /// Launch arguments for testing without a capture card, e.g. `-LumenDemo YES -LumenPreset retro,stats`.
    private func applyLaunchOptions() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "LumenDemo") { capture.demoEnabled = true }
        let presets = (defaults.string(forKey: "LumenPreset") ?? "").split(separator: ",").map(String.init)
        for preset in presets {
            if let feature = ProFeature.required(forPreset: preset), !unlocked(feature) { continue }
            switch preset {
            case "neutral": settings.look = Look(); settings.camera = CameraTools(); settings.luminance = 1; settings.flipHorizontal = false; settings.flipVertical = false; settings.showStats = false; settings.gameMode = false
            case "retro": settings.look.retro.enabled = true; settings.look.scaleMode = .integer
            case "lcd": settings.look.lcd.enabled = true; settings.look.scaleMode = .integer
            case "aperture", "slot", "shadow":
                settings.look.retro.enabled = true
                settings.look.retro.mask = 0.7
                settings.look.retro.maskStyle = MaskStyle(rawValue: preset) ?? .aperture
                settings.look.scaleMode = .integer
            case "composite": settings.look.composite = CompositeEffect(enabled: true, strength: 0.7)
            case "handheldcolors": settings.look.lcd.handheldColors = true
            case "arcade", "livingroom", "colourhandheld":
                let names = ["arcade": "Arcade CRT", "livingroom": "Living Room TV", "colourhandheld": "Colour Handheld"]
                if let look = SavedLook.builtIn.first(where: { $0.name == names[preset] })?.look { settings.look = look }
            case "picture": settings.look.picture = PictureAdjustment(brightness: 0.05, contrast: 1.3, saturation: 0, hue: 0, gamma: 1)
            case "dim": settings.luminance = 0.3
            case "fill": settings.look.scaleMode = .fill
            case "aspect43": settings.look.aspect = .r4x3
            case "crop": settings.look.crop = 0.1
            case "mirror": settings.flipHorizontal = true
            case "zoom": zoom = 2.5; pan = CGPoint(x: 0.2, y: 0.1)
            case "stats": settings.showStats = true
            case "game": settings.gameMode = true
            case "freeze": frozen = true
            case "peaking": settings.camera.peaking = true
            case "zebras": settings.camera.zebras = true; settings.camera.zebraLevel = 72
            case "falsecolor": settings.camera.falseColor = true
            case "waveform": settings.camera.waveform = true
            case "guides": settings.camera.guides = true; settings.camera.safeAreas = true
            case "desqueeze": settings.camera.desqueeze = .x200
            case "lut":
                if let path = defaults.string(forKey: "LumenLUTFile") {
                    settings.camera.lutName = try? LUTStore.shared.install(from: URL(fileURLWithPath: path))
                }
                settings.camera.lut = settings.camera.lutName != nil
            case "pip":
                Task {
                    var waited = 0
                    while !(isLive && pip.isPossible && scenePhase == .active), waited < 100 {
                        waited += 1
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    togglePictureInPicture()
                }
            default: break
            }
        }
        if defaults.bool(forKey: "LumenShowSettings") { showSettings = true }
        #if DEBUG
        if defaults.bool(forKey: "LumenLandscape") {
            let scene = UIApplication.shared.connectedScenes.first { $0.session.role == .windowApplication } as? UIWindowScene
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
        #endif
        let recordSeconds = defaults.double(forKey: "LumenRecordSeconds")
        if recordSeconds > 0, unlocked(.recording) {
            Task {
                try? await Task.sleep(for: .seconds(1))
                startRecording()
                try? await Task.sleep(for: .seconds(recordSeconds))
                stopRecording()
            }
        }
    }
}

struct Stats: Equatable {
    var inputFPS: Double
    var outputFPS: Double
    var dropped: UInt64
    var latencyMS: Double?
    var appLatencyMS: Double?
}

/// Recording timer, freeze and zoom indicators, and the stats readout. Visible even when the controls are hidden.
struct StatusBadges: View {
    let recordingSince: Date?
    let frozen: Bool
    let zoom: CGFloat
    let gameMode: Bool
    let external: Bool
    let stats: Stats?

    var body: some View {
        VStack {
            HStack(alignment: .top, spacing: 8) {
                if let recordingSince {
                    TimelineView(.periodic(from: recordingSince, by: 1)) { context in
                        badge {
                            Circle().fill(.red).frame(width: 10, height: 10)
                            Text(elapsed(since: recordingSince, now: context.date)).monospacedDigit()
                        }
                    }
                }
                if frozen {
                    badge { Image(systemName: "pause.fill"); Text("Frozen") }
                }
                if gameMode {
                    badge { Image(systemName: "bolt.fill"); Text("Game Mode") }
                }
                if zoom > 1.01 {
                    badge { Image(systemName: "plus.magnifyingglass"); Text(String(format: "%.1f×", zoom)) }
                }
                if external {
                    badge { Image(systemName: "tv"); Text("External display") }
                }
                Spacer()
                if let stats {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(String(format: "In %.0f fps · Out %.0f fps", stats.inputFPS, stats.outputFPS))
                        Text(statsLine(stats))
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 84)
            Spacer()
        }
        .allowsHitTesting(false)
    }

    private func badge<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) { content() }
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(.black.opacity(0.55), in: Capsule())
    }

    private func elapsed(since start: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func statsLine(_ stats: Stats) -> String {
        let latency = stats.latencyMS.map { String(format: "%.0f ms", $0) } ?? "–"
        let app = stats.appLatencyMS.map { String(format: " (Lumen %.1f ms)", $0) } ?? ""
        return "Dropped \(stats.dropped) · Delay \(latency)\(app)"
    }
}
