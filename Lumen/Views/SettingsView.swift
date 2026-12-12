import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Bindable var settings: DisplaySettings
    let capture: CaptureManager
    let upscaleSupported: Bool
    let maxLuminance: Float
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    @State private var paywall: ProFeature?
    @State private var naming = false
    @State private var newLookName = ""
    @State private var importingLUT = false
    @State private var lutError: String?

    private enum Effect: String, CaseIterable, Identifiable {
        case none, crt, lcd
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: "None"
            case .crt: "CRT"
            case .lcd: "LCD grid"
            }
        }
    }

    /// What's on screen: Pro effects a free copy has saved show as off.
    private var look: Look { settings.look.allowed(isPro: store.isPro) }

    private var effect: Binding<Effect> {
        Binding(
            get: { look.retro.enabled ? .crt : (look.lcd.enabled ? .lcd : .none) },
            set: {
                settings.look.retro.enabled = $0 == .crt
                settings.look.lcd.enabled = $0 == .lcd
            })
    }

    private var composite: Binding<Bool> {
        Binding(get: { look.composite.enabled }, set: { settings.look.composite.enabled = $0 })
    }

    var body: some View {
        NavigationStack {
            Form {
                proSection

                looksSection

                Section {
                    Toggle("Game Mode", isOn: $settings.gameMode)
                } footer: {
                    Text("Skips upscaling and the audio delay, and picks the capture format with the least delay. Your saved settings come back when it's off.")
                }

                Section("Display") {
                    Picker("Scaling", selection: $settings.look.scaleMode) {
                        ForEach(ScaleMode.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Aspect ratio", selection: $settings.look.aspect) {
                        ForEach(AspectMode.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Remove black bars", isOn: $settings.look.autoCrop)
                    LabeledSlider("Overscan crop", value: $settings.look.crop, range: 0...Float(Framing.maxCrop), format: percent)
                    Toggle("Sharp pixels", isOn: $settings.look.sharpPixels)
                    Toggle("Upscale to screen resolution", isOn: $settings.look.upscale)
                        .disabled(!upscaleSupported || settings.gameMode)
                    if !upscaleSupported {
                        Text("Upscaling needs \(Self.deviceArticle) with MetalFX support.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("Mirror", isOn: $settings.flipHorizontal)
                    Toggle("Upside down", isOn: $settings.flipVertical)
                    Toggle("Keep controls visible", isOn: $settings.keepControlsVisible)
                    Toggle("Show stats", isOn: $settings.showStats)
                }

                Section {
                    LabeledSlider("Screen brightness", value: luminanceTrack, range: 0...1, format: { luminanceText(LuminanceScale.luminance(at: $0, maximum: maxLuminance)) })
                } header: {
                    Text("Brightness")
                } footer: {
                    Text(maxLuminance > 1
                         ? "Below 100% dims past the \(Self.screenName)'s lowest setting. Above it uses the screen's HDR headroom."
                         : "Below 100% dims past the \(Self.screenName)'s lowest setting.")
                }

                Section("Picture") {
                    LabeledSlider("Brightness", value: $settings.look.picture.brightness, range: -0.5...0.5, format: signed)
                    LabeledSlider("Contrast", value: $settings.look.picture.contrast, range: 0.5...2, format: percent)
                    LabeledSlider("Saturation", value: $settings.look.picture.saturation, range: 0...2, format: percent)
                    LabeledSlider("Hue", value: $settings.look.picture.hue, range: -180...180, format: { "\(Int($0))°" })
                    LabeledSlider("Gamma", value: $settings.look.picture.gamma, range: 0.5...2, format: { String(format: "%.2f", $0) })
                    Button("Reset Picture") { settings.look.picture = .neutral }
                        .disabled(settings.look.picture == .neutral)
                }

                Section("Effect") {
                    Picker("Effect", selection: effect) {
                        ForEach(Effect.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .proGated(.effects) { settings.look.retro.enabled = true; settings.look.lcd.enabled = false }
                    switch effect.wrappedValue {
                    case .crt:
                        LabeledSlider("Curvature", value: $settings.look.retro.curvature, range: 0...0.25, format: percentOf(0.25))
                        LabeledSlider("Scanlines", value: $settings.look.retro.scanlines, range: 0...1, format: percent)
                        Picker("Mask", selection: $settings.look.retro.maskStyle) {
                            ForEach(MaskStyle.allCases) { Text($0.label).tag($0) }
                        }
                        LabeledSlider("Mask strength", value: $settings.look.retro.mask, range: 0...1, format: percent)
                        LabeledSlider("Vignette", value: $settings.look.retro.vignette, range: 0...1, format: percent)
                        Button("Reset CRT") { settings.look.retro = RetroEffect(enabled: true) }
                    case .lcd:
                        LabeledSlider("Grid strength", value: $settings.look.lcd.grid, range: 0...1, format: percent)
                        Toggle("Handheld colours", isOn: $settings.look.lcd.handheldColors)
                        Text("Works best with Pixel Perfect scaling and Sharp pixels.")
                            .font(.footnote).foregroundStyle(.secondary)
                    case .none:
                        EmptyView()
                    }
                }

                cameraSection

                Section {
                    Toggle("Composite video", isOn: composite)
                        .proGated(.effects) { settings.look.composite.enabled = true }
                    if look.composite.enabled {
                        LabeledSlider("Softness", value: $settings.look.composite.strength, range: 0...1, format: percent)
                    }
                } header: {
                    Text("Signal")
                } footer: {
                    Text("Smears colour sideways and softens the picture slightly. Works with or without the CRT effect.")
                }

                Section {
                    Toggle("Play capture audio", isOn: $settings.audioEnabled)
                    LabeledSlider("Volume", value: $settings.volume, range: 0...1, format: percent)
                        .disabled(!settings.audioEnabled)
                    LabeledSlider("Audio delay", value: $settings.audioDelay, range: 0...300, format: { "\(Int($0.rounded())) ms" })
                        .disabled(!settings.audioEnabled || settings.gameMode)
                } header: {
                    Text("Audio")
                } footer: {
                    Text("If the sound runs ahead of the picture, add delay until lips and hits line up.")
                }

                RecordingSettingsSection(settings: settings, mode: capture.activeMode)

                Section("Source") {
                    #if os(macOS)
                    if capture.sources.isEmpty {
                        LabeledContent("Device", value: capture.deviceName ?? "None")
                    } else {
                        Picker("Device", selection: Binding(
                            get: { capture.source },
                            set: { if let source = $0 { capture.select(source) } }
                        )) {
                            if capture.source == nil { Text("None").tag(CaptureSource?.none) }
                            ForEach(capture.sources) { Text($0.name).tag(Optional($0)) }
                        }
                    }
                    #else
                    LabeledContent("Device", value: capture.deviceName ?? "None")
                    #endif
                    if !capture.modes.isEmpty {
                        Picker("Format", selection: Binding(
                            get: { capture.activeMode },
                            set: { if let mode = $0 { capture.select(mode) } }
                        )) {
                            ForEach(capture.modes) { Text($0.label).tag(Optional($0)) }
                        }
                    }
                    #if os(iOS)
                    if capture.status == .running {
                        LabeledContent("Split View and Stage Manager", value: capture.multitaskingEnabled ? "On" : "Off")
                    }
                    #endif
                    Toggle("Test pattern", isOn: Binding(get: { capture.demoEnabled }, set: { capture.demoEnabled = $0 }))
                }

                Section {
                    shortcutRow("Screenshot", "S")
                    shortcutRow("Record", "R")
                    shortcutRow("Freeze frame", "Space")
                    shortcutRow("Mute", "M")
                    shortcutRow("Cycle scaling", "Z")
                    shortcutRow("Show stats", "I")
                    shortcutRow("Game Mode", "G")
                    shortcutRow("Reset zoom", "0")
                    shortcutRow(Self.floatName, "P")
                    shortcutRow("Brightness", "↑ ↓")
                    shortcutRow("Settings", "⌘ ,")
                } header: {
                    Text("Keyboard")
                } footer: {
                    Text(Self.gestures)
                }
            }
            .navigationTitle("Lumen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            #else
            .formStyle(.grouped)
            .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 720)
            #endif
            .paywall($paywall)
            .alert("Save Look", isPresented: $naming) {
                TextField("Name", text: $newLookName)
                Button("Save") { settings.saveLook(named: newLookName) }
                    .disabled(newLookName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Saves scaling, aspect, crop, picture and effect settings. Camera tools stay as they are when you switch looks.")
            }
            .fileImporter(isPresented: $importingLUT, allowedContentTypes: [UTType(filenameExtension: "cube") ?? .data], onCompletion: importLUT)
            .alert("Couldn't import the LUT", isPresented: Binding(get: { lutError != nil }, set: { if !$0 { lutError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(lutError ?? "")
            }
        }
    }

    /// The camera tools as they work now: without Lumen Pro they show as off, keeping the saved choices.
    private var camera: CameraTools { settings.camera.allowed(isPro: store.isPro) }

    private func camera<T>(_ key: WritableKeyPath<CameraTools, T>) -> Binding<T> {
        Binding(get: { camera[keyPath: key] }, set: { settings.camera[keyPath: key] = $0 })
    }

    private var cameraSection: some View {
        Section {
            Toggle("Focus peaking", isOn: camera(\.peaking))
                .proGated(.focusPeaking) { settings.camera.peaking = true }
            if camera.peaking {
                Picker("Peaking colour", selection: $settings.camera.peakingColor) {
                    ForEach(PeakingColor.allCases) { Text($0.label).tag($0) }
                }
                LabeledSlider("Sensitivity", value: $settings.camera.peakingSensitivity, range: 0...1, format: percent)
            }
            Toggle("Zebras", isOn: camera(\.zebras))
                .proGated(.zebras) { settings.camera.zebras = true }
            if camera.zebras {
                LabeledSlider("Zebra level", value: $settings.camera.zebraLevel, range: CameraTools.zebraRange, format: { "\(Int($0.rounded()))%" })
            }
            Toggle("False colour", isOn: camera(\.falseColor))
                .proGated(.falseColor) { settings.camera.falseColor = true }
            if camera.falseColor {
                FalseColorLegend()
            }
            Toggle("Waveform", isOn: camera(\.waveform))
                .proGated(.waveform) { settings.camera.waveform = true }
            Toggle("Vectorscope", isOn: camera(\.vectorscope))
                .proGated(.vectorscope) { settings.camera.vectorscope = true }
            Toggle("RGB histogram", isOn: camera(\.histogram))
                .proGated(.histogram) { settings.camera.histogram = true }
            Toggle("Frame guides", isOn: camera(\.guides))
                .proGated(.frameGuides) { settings.camera.guides = true }
            if camera.guides {
                Picker("Frame lines", selection: $settings.camera.frameLine) {
                    ForEach(FrameLine.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Centre cross", isOn: $settings.camera.centreCross)
                Toggle("Rule of thirds", isOn: $settings.camera.thirds)
                Toggle("Safe areas (90% and 80%)", isOn: $settings.camera.safeAreas)
            }
            Picker("Anamorphic de-squeeze", selection: camera(\.desqueeze)) {
                ForEach(Desqueeze.allCases) { Text($0.label).tag($0) }
            }
            .proGated(.desqueeze)
            Toggle("Apply LUT", isOn: camera(\.lut))
                .disabled(settings.camera.lutName == nil)
                .proGated(.luts)
            LabeledContent("LUT", value: settings.camera.lutName.map { ($0 as NSString).deletingPathExtension } ?? "None")
            if let failed = settings.lutFailure {
                Text(LUTStore.failureMessage(for: failed))
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button("Import LUT…") { importingLUT = true }
                .proGated(.luts) { importingLUT = true }
            if let name = settings.camera.lutName {
                Button("Remove LUT", role: .destructive) {
                    LUTStore.shared.remove(name)
                    settings.camera.lutName = nil
                    settings.camera.lut = false
                }
            }
        } header: {
            Text("Camera tools")
        } footer: {
            Text("Peaking, zebras, false colour and the scopes read the camera's signal, before the LUT and picture adjustments. Screenshots keep the camera's own picture; recordings keep the LUT when Record with look is on. LUTs are .cube files with 17, 33 or 65 points.")
        }
    }

    private func importLUT(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        Task {
            do {
                let name = try await Task.detached(priority: .userInitiated) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try LUTStore.shared.install(from: url)
                }.value
                settings.camera.lutName = name
                settings.camera.lut = true
            } catch {
                lutError = error.localizedDescription
            }
        }
    }

    private var proSection: some View {
        Section {
            NavigationLink {
                PaywallView()
            } label: {
                LabeledContent("Lumen Pro", value: store.isPro ? "Unlocked" : store.product?.displayPrice ?? "")
            }
            if !store.isPro {
                Button("Restore Purchase") { Task { await store.restore() } }
                    .disabled(store.isWorking)
                if let message = store.message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
            }
        } footer: {
            if !store.isPro {
                Text(Self.proSummary)
            }
        }
    }

    private var looksSection: some View {
        Section {
            ForEach(SavedLook.builtIn) { lookRow($0) }
            ForEach(settings.savedLooks) { saved in
                lookRow(saved)
                    #if os(macOS)
                    .contextMenu {
                        Button("Delete", role: .destructive) {
                            if let i = settings.savedLooks.firstIndex(of: saved) { settings.deleteLooks(at: [i]) }
                        }
                    }
                    #endif
            }
            .onDelete { settings.deleteLooks(at: $0) }
            Button("Save Current Look…") {
                newLookName = ""
                naming = true
            }
            .proGated(.savedLooks) { newLookName = ""; naming = true }
        } header: {
            Text("Looks")
        } footer: {
            Text(Self.deleteHint)
        }
    }

    @ViewBuilder private func lookRow(_ saved: SavedLook) -> some View {
        let row = Button {
            settings.look = saved.look
        } label: {
            HStack {
                Text(saved.name).foregroundStyle(.primary)
                Spacer()
                if look == saved.look {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if let feature = saved.proFeature {
            row.proGated(feature) { settings.look = saved.look }
        } else {
            row
        }
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        LabeledContent(title) {
            Text(keys).font(.callout.monospaced()).foregroundStyle(.secondary)
        }
    }

    #if os(macOS)
    private static let deviceArticle = "a Mac"
    private static let screenName = "display"
    private static let floatName = "Float on Top"
    private static let gestures = "Pinch on the trackpad to zoom, drag to move around. Double-click to reset the zoom, or to go full screen."
    private static let deleteHint = "Control-click a look you saved to delete it."
    private static let proSummary = "Adds retro effects, every look, camera tools, recording and Float on Top."
    #else
    private static let deviceArticle = "an iPad"
    private static let screenName = "iPad"
    private static let floatName = "Picture in Picture"
    private static let gestures = "Pinch to zoom, drag to move around, double-tap to reset."
    private static let deleteHint = "Swipe left on a look you saved to delete it."
    private static let proSummary = "Adds retro effects, every look, camera tools, recording, Picture in Picture and external displays."
    #endif

    private var luminanceTrack: Binding<Float> {
        Binding(
            get: { LuminanceScale.position(for: settings.luminance, maximum: maxLuminance) },
            set: { settings.luminance = LuminanceScale.luminance(at: $0, maximum: maxLuminance) }
        )
    }

    private func luminanceText(_ v: Float) -> String {
        v > 1.01 ? String(format: "HDR %.1f×", v) : "\(Int((v * 100).rounded()))%"
    }
    private func percent(_ v: Float) -> String { "\(Int((v * 100).rounded()))%" }
    private func signed(_ v: Float) -> String { String(format: "%+d", Int((v * 100).rounded())) }
    private func percentOf(_ max: Float) -> (Float) -> String { { "\(Int(($0 / max * 100).rounded()))%" } }
}

struct LabeledSlider: View {
    let title: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let format: (Float) -> String

    init(_ title: String, value: Binding<Float>, range: ClosedRange<Float>, format: @escaping (Float) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.format = format
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(format(value)).foregroundStyle(.secondary).monospacedDigit()
                    .accessibilityHidden(true)
            }
            Slider(value: $value, in: range) { Text(title) }
                .accessibilityValue(format(value))
        }
    }
}
