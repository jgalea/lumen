import StoreKit
import SwiftUI

struct ContentView: View {
    @State private var settings = DisplaySettings()
    @State private var capture: CaptureManager
    @State private var audio = AudioPassthrough()
    @State private var renderer: Renderer?
    #if os(iOS)
    @State private var pip: PictureInPicture
    #endif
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
    @State private var pointerOnControls = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverRunning
    @Environment(Store.self) private var store
    @Environment(\.requestReview) private var requestReview
    #if os(iOS)
    private let external = ExternalDisplay.shared
    #else
    @State private var floating = false
    @State private var pointerInside = false
    @Environment(\.openSettings) private var openSettings
    @EnvironmentObject private var app: AppDelegate
    #endif

    /// The Mac app owns the settings and capture, so its Settings window and menus share them.
    init(settings: DisplaySettings? = nil, capture: CaptureManager? = nil) {
        let capture = capture ?? CaptureManager()
        _settings = State(initialValue: settings ?? DisplaySettings())
        _capture = State(initialValue: capture)
        _renderer = State(initialValue: Renderer(frames: capture.frames))
        #if os(iOS)
        _pip = State(initialValue: PictureInPicture(frames: capture.frames))
        #endif
    }

    private var isLive: Bool { capture.status == .running || capture.status == .demo }

    private var liveSource: CaptureSource? { capture.status == .running ? capture.source : nil }

    private var videoSuspended: Bool {
        #if DEBUG
        // Background QA launches the app hidden; this keeps the picture drawing so a capture of the window shows it.
        if UserDefaults.standard.bool(forKey: "LumenDrawHidden") { return pictureAway }
        #endif
        return pictureAway || scenePhase == .background
    }

    /// The picture has moved to the Picture in Picture window, so this one steps aside.
    private var pictureAway: Bool {
        #if os(iOS)
        pip.isActive
        #else
        false
        #endif
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            #if os(iOS)
            // While the picture floats, the system draws its own "playing in Picture in Picture" placeholder in this layer.
            if PictureInPicture.isSupported {
                PictureInPictureLayerView(pip: pip)
                    .ignoresSafeArea()
            }
            #endif

            if let renderer {
                VideoView(renderer: renderer, config: renderConfig, suspended: videoSuspended)
                    .ignoresSafeArea()
                    .opacity(pictureAway ? 0 : 1)
            }

            if isLive, !pictureAway, camera.guides || !camera.activeScopes.isEmpty {
                CameraOverlay(tools: camera, picture: pictureRect, insets: scopeInsets)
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

            // The Game Mode badge goes with the controls, so nothing sits over the picture while playing.
            StatusBadges(recordingSince: recordingSince, frozen: frozen, zoom: zoom,
                         gameMode: settings.gameMode && (controlsVisible || settings.keepControlsVisible),
                         external: externalConnected, stats: settings.showStats ? stats : nil)

            if controlsVisible || settings.keepControlsVisible {
                #if os(iOS)
                ControlsBar(capture: capture, settings: settings, audio: audio,
                            isRecording: recorder != nil, isFrozen: frozen, pip: pip,
                            onSnapshot: snapshot, onRecord: toggleRecording,
                            onFreeze: toggleFreeze, onPictureInPicture: togglePictureInPicture,
                            onSettings: { showSettings = true })
                    .transition(.opacity)
                #else
                ControlsBar(capture: capture, settings: settings, audio: audio,
                            isRecording: recorder != nil, isFrozen: frozen, isFloating: floating,
                            onSnapshot: snapshot, onRecord: toggleRecording,
                            onFreeze: toggleFreeze, onFloat: toggleFloat,
                            onSettings: { openSettings() })
                    .transition(.opacity)
                #endif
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

            #if os(iOS)
            if !showSettings {
                KeyboardShortcuts(actions: shortcutActions)
            }
            #endif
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
        #if os(iOS)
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
        #else
        .background {
            WindowControl(aspect: windowAspect, floating: floating, chromeVisible: chromeVisible, zoomed: zoom > 1)
                .frame(width: 0, height: 0)
        }
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { doubleClick() })
        .onTapGesture { showControls() }
        .gesture(magnify().simultaneously(with: drag()))
        .onContinuousHover { hovered($0) }
        .focusedSceneValue(\.monitor, menuContext)
        #endif
        .paywall($paywall)
        .task {
            await store.start()
            applyLaunchOptions()
            await capture.start()
            scheduleHide()
        }
        .task(id: settings.showStats) { await pollStats() }
        .task { await watchSignal() }
        .task(id: liveSource) {
            // A card's picture live for a few minutes counts as real use; the test pattern doesn't.
            guard liveSource != nil else { return }
            try? await Task.sleep(for: ReviewPrompt.liveTime)
            guard !Task.isCancelled else { return }
            ReviewPrompt.shared.noteLiveUse()
            askForReview()
        }
        .onChange(of: recorder == nil) { askForReview() }
        .onChange(of: renderConfig) { recorder?.look?.config = renderConfig }
        .onAppear {
            #if os(iOS)
            external.frames = capture.frames
            #endif
            renderer?.onLUTFailure = { name in settings.lutFailure = name }
        }
        .onChange(of: settings.lutFailure) {
            if let name = settings.lutFailure { show(LUTStore.failureMessage(for: name)) }
        }
        #if os(iOS)
        .onChange(of: renderConfig, initial: true) { external.config = renderConfig }
        .onChange(of: isLive, initial: true) { external.isLive = isLive }
        .onChange(of: voiceOverRunning) { if voiceOverRunning { controlsVisible = true } }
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
        #else
        .onChange(of: store.isPro) {
            if !store.isPro {
                floating = false
                if recorder != nil { stopRecording() }
            }
        }
        #endif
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
        }
        // The one trigger for the card's audio: a card coming or going, or another card with its own audio device.
        .onChange(of: liveSource) {
            audio.stop()
            Task { await syncAudio() }
        }
        .onChange(of: capture.activeMode) {
            // A movie track can't change size, so a new format ends the recording and saves it.
            if recorder != nil { stopRecording() }
        }
        #if os(iOS)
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
        #endif
        .animation(.easeInOut(duration: 0.2), value: controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: toast)
        .animation(.easeOut(duration: 0.25), value: flash)
        .animation(.easeInOut(duration: 0.25), value: noSignal)
    }

    private var wantsUpscale: Bool { settings.look.upscale && !settings.gameMode }
    private var effectiveAudioDelay: Float { settings.gameMode ? 0 : settings.audioDelay }

    @ScaledMetric(relativeTo: .title3) private var barIcon: CGFloat = 44
    /// The brightness bar's icon, which sets that bar's height as the text size grows.
    @ScaledMetric(relativeTo: .body) private var brightnessIcon: CGFloat = 18
    @Environment(\.dynamicTypeSize) private var dynamicType

    private var scopeInsets: ScopeInsets {
        ScopeInsets(barGrowth: barIcon - 44, brightnessGrowth: brightnessIcon - 18, accessibilitySize: dynamicType.isAccessibilitySize)
    }

    private var renderConfig: RenderConfig {
        var look = settings.look.allowed(isPro: store.isPro)
        look.upscale = wantsUpscale
        return RenderConfig(look: look, camera: camera, luminance: min(settings.luminance, maxLuminance),
                     flipHorizontal: settings.flipHorizontal, flipVertical: settings.flipVertical,
                     zoom: zoom, pan: pan, frozen: frozen,
                     scopeInsets: scopeInsets)
    }

    private var camera: CameraTools { settings.camera.allowed(isPro: store.isPro) }

    private var maxLuminance: Float { Screen.maxLuminance }

    private var externalConnected: Bool {
        #if os(iOS)
        external.isConnected
        #else
        false
        #endif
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

    private func stepLuminance(by delta: Float) {
        let track = LuminanceScale.position(for: settings.luminance, maximum: maxLuminance) + delta
        settings.luminance = LuminanceScale.luminance(at: track, maximum: maxLuminance)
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
        // VoiceOver users need the controls to stay put.
        if voiceOverRunning { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, !showSettings, !pointerOnControls {
                controlsVisible = false
                #if os(macOS)
                // Like a video player, the pointer goes too until it moves again.
                if pointerInside { NSCursor.setHiddenUntilMouseMoves(true) }
                #endif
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

    /// Asks for a rating once Lumen has seen real use, never over a recording, the paywall or Settings.
    private func askForReview() {
        guard paywall == nil, !showSettings else { return }
        if ReviewPrompt.shared.shouldAsk(isRecording: recorder != nil) { requestReview() }
    }

    /// Opens the paywall when the feature needs Lumen Pro. `then` runs if Pro unlocks from that paywall.
    private func unlocked(_ feature: ProFeature, then unlock: (() -> Void)? = nil) -> Bool {
        if store.isPro { return true }
        store.afterUnlock = unlock
        paywall = feature
        return false
    }

    #if os(iOS)
    private func togglePictureInPicture() {
        if pip.isActive {
            pip.stop()
        } else if unlocked(.pictureInPicture, then: togglePictureInPicture), isLive, pip.isPossible {
            // PiP needs an active playback session before it starts, even with the card's sound muted.
            audio.holdsSession = true
            pip.start()
        }
    }
    #else
    /// The Mac's stand-in for Picture in Picture: the window stays above every other app's.
    private func toggleFloat() {
        guard floating || unlocked(.pictureInPicture, then: toggleFloat) else { return }
        floating.toggle()
        show(floating ? "Floating on top" : "Float on Top off")
    }

    private func togglePictureInPicture() {
        toggleFloat()
    }

    private func showControls() {
        if !controlsVisible { controlsVisible = true }
        scheduleHide()
    }

    /// Moving the pointer over the picture brings the controls back; they stay while it rests on them.
    private func hovered(_ phase: HoverPhase) {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "LumenFullScreen") { return }
        #endif
        switch phase {
        case .active(let point):
            pointerInside = true
            pointerOnControls = point.y < 110 || point.y > screenSize.height - 90
            showControls()
        case .ended:
            pointerInside = false
            pointerOnControls = false
            scheduleHide()
        }
    }

    private func doubleClick() {
        if zoom > 1 {
            resetZoom()
        } else {
            NSApp.keyWindow?.toggleFullScreen(nil)
        }
    }

    /// The shape the window keeps while resized: the picture's, after any aspect override or de-squeeze.
    private var windowAspect: CGSize {
        guard sourceSize.width > 0, sourceSize.height > 0 else { return CGSize(width: 16, height: 9) }
        let framing = renderConfig.framing
        if let ratio = framing.aspect { return CGSize(width: ratio, height: 1) }
        return CGSize(width: sourceSize.width * framing.desqueeze, height: sourceSize.height)
    }

    private var chromeVisible: Bool { controlsVisible || settings.keepControlsVisible || !isLive }

    private var menuContext: MonitorContext {
        MonitorContext(isLive: isLive, isRecording: recorder != nil, isFrozen: frozen, isFloating: floating,
                       actions: shortcutActions, showPaywall: ShowPaywall { _ = unlocked($0, then: $1) })
    }
    #endif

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
                show("Screenshot saved to \(Snapshot.destination)")
            } catch Snapshot.Failure.denied {
                #if os(iOS)
                show("Allow Photos access in Settings to save screenshots")
                #else
                show("Lumen couldn't save to the Pictures folder")
                #endif
            } catch {
                show("No picture to save")
            }
        }
    }

    // MARK: Recording

    private func toggleRecording() {
        if recorder != nil {
            stopRecording()
        } else if unlocked(.recording, then: startRecording) {
            startRecording()
        }
    }

    private func startRecording() {
        guard isLive else { return }
        let look = settings.recordWithLook && renderConfig.recorded.changesPicture
            ? RecordRenderer(config: renderConfig, bars: capture.frames.bars) : nil
        let r = Recorder(audioFormat: audio.inputFormat, codec: settings.recordingCodec.resolved(), look: look)
        capture.frames.setSink { r.appendVideo($0, time: $1) }
        if r.recordsAudio { audio.setSink { r.appendAudio($0, time: $1) } }
        recorder = r
        recordingSince = Date()
        #if os(macOS)
        // Quitting, or closing the window, which quits, waits for this to save the recording.
        app.finishRecording = { [capture, audio] in
            capture.frames.setSink(nil)
            audio.setSink(nil)
            await save(r)
        }
        #endif
    }

    private func stopRecording() {
        guard let r = recorder else { return }
        capture.frames.setSink(nil)
        audio.setSink(nil)
        recorder = nil
        recordingSince = nil
        #if os(iOS)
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
        #else
        app.finishRecording = nil
        Task { await save(r) }
        #endif
    }

    #if os(macOS)
    private func save(_ r: Recorder) async {
        do {
            try Recorder.saveToMovies(try await r.finish())
            show("Recording saved to Movies")
        } catch Recorder.Failure.denied {
            show("Lumen couldn't save to the Movies folder")
        } catch {
            show("The recording couldn't be saved")
        }
    }
    #endif

    // MARK: Audio and stats

    private func syncAudio() async {
        let wanted = settings.audioEnabled && capture.status == .running
        if wanted {
            audio.volume = settings.volume
            audio.delay = effectiveAudioDelay
            await audio.start(for: capture.source)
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
        #if DEBUG
        let logging = UserDefaults.standard.bool(forKey: "LumenLogStats")
        #else
        let logging = false
        #endif
        guard settings.showStats || logging else {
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
                #if os(macOS)
                let skipped = renderer?.skipped ?? 0
                #else
                let skipped: UInt64 = 0
                #endif
                print(String(format: "LUMENSTATS %@ in %.0f out %.0f dropped %llu skipped %llu delay %.1f lumen %.2f",
                             capture.activeMode?.label ?? "-", stats.inputFPS, stats.outputFPS, stats.dropped, skipped,
                             stats.latencyMS ?? -1, stats.appLatencyMS ?? -1))
                // Redirected to a file, stdout is block-buffered; flush so a test can read the lines as they come.
                fflush(stdout)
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
            brighter: { stepLuminance(by: 0.025) },
            dimmer: { stepLuminance(by: -0.025) },
            settings: openSettingsWindow)
    }

    private func openSettingsWindow() {
        #if os(iOS)
        showSettings = true
        #else
        openSettings()
        #endif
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
            case "vectorscope": settings.camera.vectorscope = true
            case "histogram": settings.camera.histogram = true
            case "guides": settings.camera.guides = true; settings.camera.safeAreas = true
            case "desqueeze": settings.camera.desqueeze = .x200
            case "lut":
                if let path = defaults.string(forKey: "LumenLUTFile") {
                    settings.camera.lutName = try? LUTStore.shared.install(from: URL(fileURLWithPath: path))
                }
                settings.camera.lut = settings.camera.lutName != nil
            case "pip":
                #if os(iOS)
                Task {
                    var waited = 0
                    while !(isLive && pip.isPossible && scenePhase == .active), waited < 100 {
                        waited += 1
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    togglePictureInPicture()
                }
                #else
                floating = true
                #endif
            default: break
            }
        }
        if defaults.bool(forKey: "LumenShowSettings") { openSettingsWindow() }
        #if DEBUG && os(iOS)
        if defaults.bool(forKey: "LumenLandscape") {
            let scene = UIApplication.shared.connectedScenes.first { $0.session.role == .windowApplication } as? UIWindowScene
            scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
        #endif
        #if DEBUG && os(macOS)
        measuredRun(screen: defaults.string(forKey: "LumenScreen").flatMap { Int($0) }, fullScreen: defaults.bool(forKey: "LumenFullScreen"),
                    seconds: defaults.double(forKey: "LumenQuitAfter"))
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

#if DEBUG && os(macOS)
extension ContentView {
    /// For latency runs: the window moved to another screen, full screen with the controls kept away,
    /// then back to a window and quit after `seconds`.
    fileprivate func measuredRun(screen: Int?, fullScreen: Bool, seconds: Double) {
        guard screen != nil || fullScreen || seconds > 0 else { return }
        Task {
            let window = { NSApp.windows.first { $0.styleMask.contains(.titled) && $0.isVisible } }
            try? await Task.sleep(for: .milliseconds(500))
            if let screen, NSScreen.screens.indices.contains(screen), let w = window() {
                let area = NSScreen.screens[screen].visibleFrame
                w.setFrameTopLeftPoint(CGPoint(x: area.minX + 40, y: area.maxY - 40))
            }
            if fullScreen {
                NSApp.activate()
                window()?.toggleFullScreen(nil)
                hideTask?.cancel()
                controlsVisible = false
            }
            guard seconds > 0 else { return }
            try? await Task.sleep(for: .seconds(seconds))
            if let w = window(), w.styleMask.contains(.fullScreen) {
                w.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(1.5))
            }
            NSApp.terminate(nil)
        }
    }
}
#endif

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
            // At accessibility sizes the badges and the stats stack instead of squeezing each other.
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            layout {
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
                if !typeSize.isAccessibilitySize { Spacer() }
                if let stats {
                    VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                        Text(String(format: "In %.0f fps · Out %.0f fps", stats.inputFPS, stats.outputFPS))
                        Text(statsLine(stats))
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, Self.topInset + max(0, scaledBarIcon - 44))
            Spacer()
        }
        .allowsHitTesting(false)
    }

    #if os(macOS)
    /// Below the controls, which sit lower on the Mac to clear the window buttons.
    private static let topInset: CGFloat = 106
    #else
    private static let topInset: CGFloat = 84
    #endif

    /// The controls bar grows with the text size, so the badges move down with it.
    @ScaledMetric(relativeTo: .title3) private var scaledBarIcon: CGFloat = 44
    @Environment(\.dynamicTypeSize) private var typeSize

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
