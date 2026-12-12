import SwiftUI

/// What the menus need from the picture window: its state and the same actions as the keyboard shortcuts.
struct MonitorContext {
    let isLive: Bool
    let isRecording: Bool
    let isFrozen: Bool
    let isFloating: Bool
    let actions: KeyboardShortcuts.Actions
    let showPaywall: ShowPaywall
}

extension FocusedValues {
    @Entry var monitor: MonitorContext?
}

/// The View and Capture menus. Their single-key shortcuts are the iPad's keyboard shortcuts, and they only
/// work while the picture window is in front, so typing in the Settings window never triggers them.
struct MonitorCommands: Commands {
    let settings: DisplaySettings
    let capture: CaptureManager
    let store: Store
    @FocusedValue(\.monitor) private var monitor

    var body: some Commands {
        CommandGroup(before: .toolbar) {
            ViewMenu(settings: settings, store: store, monitor: monitor)
                .disabled(monitor == nil)
            Divider()
        }
        CommandMenu("Capture") {
            CaptureMenu(settings: settings, capture: capture, monitor: monitor)
                .disabled(monitor == nil)
        }
    }
}

private struct ViewMenu: View {
    @Bindable var settings: DisplaySettings
    let store: Store
    let monitor: MonitorContext?

    var body: some View {
        Picker("Scaling", selection: $settings.look.scaleMode) {
            ForEach(ScaleMode.allCases) { Text($0.label).tag($0) }
        }
        Button("Next Scaling Mode") { monitor?.actions.cycleScale() }
            .keyboardShortcut("z", modifiers: [])
        Picker("Aspect Ratio", selection: $settings.look.aspect) {
            ForEach(AspectMode.allCases) { Text($0.label).tag($0) }
        }
        Toggle("Remove Black Bars", isOn: $settings.look.autoCrop)
        Menu("Looks") {
            ForEach(settings.allLooks) { saved in
                Toggle(saved.name, isOn: Binding(get: { look == saved.look }, set: { _ in choose(saved) }))
            }
        }
        Divider()
        Toggle("Show Stats", isOn: Binding(get: { settings.showStats }, set: { _ in monitor?.actions.toggleStats() }))
            .keyboardShortcut("i", modifiers: [])
        Toggle("Game Mode", isOn: Binding(get: { settings.gameMode }, set: { _ in monitor?.actions.toggleGameMode() }))
            .keyboardShortcut("g", modifiers: [])
        Toggle("Float on Top", isOn: Binding(get: { monitor?.isFloating ?? false }, set: { _ in monitor?.actions.pictureInPicture() }))
            .keyboardShortcut("p", modifiers: [])
        Divider()
        Button("Brighter") { monitor?.actions.brighter() }
            .keyboardShortcut(.upArrow, modifiers: [])
        Button("Dimmer") { monitor?.actions.dimmer() }
            .keyboardShortcut(.downArrow, modifiers: [])
        Button("Reset Zoom") { monitor?.actions.resetZoom() }
            .keyboardShortcut("0", modifiers: [])
        Toggle("Mirror", isOn: $settings.flipHorizontal)
        Toggle("Upside Down", isOn: $settings.flipVertical)
        Divider()
        Menu("Camera Tools") {
            tool("Focus Peaking", .focusPeaking, \.peaking)
            tool("Zebras", .zebras, \.zebras)
            tool("False Colour", .falseColor, \.falseColor)
            tool("Waveform", .waveform, \.waveform)
            tool("Frame Guides", .frameGuides, \.guides)
            if store.isPro {
                Picker("De-squeeze", selection: $settings.camera.desqueeze) {
                    ForEach(Desqueeze.allCases) { Text($0.label).tag($0) }
                }
            } else {
                Button("De-squeeze…") { monitor?.showPaywall(.desqueeze) }
            }
            tool("LUT", .luts, \.lut)
                .disabled(store.isPro && settings.camera.lutName == nil)
        }
    }

    private var look: Look { settings.look.allowed(isPro: store.isPro) }

    private func choose(_ saved: SavedLook) {
        if let feature = saved.proFeature, !store.isPro {
            monitor?.showPaywall(feature, then: { settings.look = saved.look })
        } else {
            settings.look = saved.look
        }
    }

    /// Without Lumen Pro each tool opens the paywall instead of switching on.
    @ViewBuilder private func tool(_ title: String, _ feature: ProFeature, _ key: WritableKeyPath<CameraTools, Bool>) -> some View {
        if store.isPro {
            Toggle(title, isOn: Binding(get: { settings.camera[keyPath: key] }, set: { settings.camera[keyPath: key] = $0 }))
        } else {
            Button("\(title)…") { monitor?.showPaywall(feature, then: { settings.camera[keyPath: key] = true }) }
        }
    }
}

private struct CaptureMenu: View {
    @Bindable var settings: DisplaySettings
    let capture: CaptureManager
    let monitor: MonitorContext?

    var body: some View {
        Picker("Device", selection: Binding(get: { capture.source }, set: { if let source = $0 { capture.select(source) } })) {
            if capture.source == nil { Text("None").tag(CaptureSource?.none) }
            ForEach(capture.sources) { Text($0.name).tag(Optional($0)) }
        }
        .disabled(capture.sources.isEmpty)
        Picker("Format", selection: Binding(get: { capture.activeMode }, set: { if let mode = $0 { capture.select(mode) } })) {
            ForEach(capture.modes) { Text($0.label).tag(Optional($0)) }
        }
        .disabled(capture.modes.isEmpty)
        Toggle("Test Pattern", isOn: Binding(get: { capture.demoEnabled }, set: { capture.demoEnabled = $0 }))
        Divider()
        Button(monitor?.isFrozen == true ? "Resume" : "Freeze Frame") { monitor?.actions.freeze() }
            .keyboardShortcut(.space, modifiers: [])
            .disabled(monitor?.isLive != true)
        Button("Take Screenshot") { monitor?.actions.snapshot() }
            .keyboardShortcut("s", modifiers: [])
            .disabled(monitor?.isLive != true)
        Button(monitor?.isRecording == true ? "Stop Recording" : "Start Recording") { monitor?.actions.record() }
            .keyboardShortcut("r", modifiers: [])
            .disabled(monitor?.isLive != true && monitor?.isRecording != true)
        Toggle("Record with Look", isOn: $settings.recordWithLook)
        Divider()
        Button(settings.audioEnabled ? "Mute" : "Unmute") { monitor?.actions.mute() }
            .keyboardShortcut("m", modifiers: [])
    }
}
