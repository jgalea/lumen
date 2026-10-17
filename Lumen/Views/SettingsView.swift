import SwiftUI

struct SettingsView: View {
    @Bindable var settings: DisplaySettings
    let capture: CaptureManager
    let upscaleSupported: Bool
    let maxLuminance: Float
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Display") {
                    Picker("Scaling", selection: $settings.scaleMode) {
                        ForEach(ScaleMode.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Sharp pixels", isOn: $settings.sharpPixels)
                    Toggle("Upscale to screen resolution", isOn: $settings.upscale)
                        .disabled(!upscaleSupported)
                    if !upscaleSupported {
                        Text("Upscaling needs an iPad with MetalFX support.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Toggle("Keep controls visible", isOn: $settings.keepControlsVisible)
                }

                Section {
                    LabeledSlider("Screen brightness", value: $settings.luminance, range: 0.05...max(1, maxLuminance), format: luminanceText)
                } header: {
                    Text("Brightness")
                } footer: {
                    Text(maxLuminance > 1
                         ? "Below 100% dims past the iPad's lowest setting. Above it uses the screen's HDR headroom."
                         : "Below 100% dims past the iPad's lowest setting. This screen has no HDR headroom right now.")
                }

                Section {
                    LabeledSlider("Brightness", value: $settings.picture.brightness, range: -0.5...0.5, format: signed)
                    LabeledSlider("Contrast", value: $settings.picture.contrast, range: 0.5...2, format: percent)
                    LabeledSlider("Saturation", value: $settings.picture.saturation, range: 0...2, format: percent)
                    LabeledSlider("Hue", value: $settings.picture.hue, range: -180...180, format: { "\(Int($0))°" })
                    LabeledSlider("Gamma", value: $settings.picture.gamma, range: 0.5...2, format: { String(format: "%.2f", $0) })
                    Button("Reset Picture") { settings.picture = .neutral }
                        .disabled(settings.picture == .neutral)
                } header: {
                    Text("Picture")
                }

                Section("Retro CRT") {
                    Toggle("CRT effect", isOn: $settings.retro.enabled)
                    if settings.retro.enabled {
                        LabeledSlider("Curvature", value: $settings.retro.curvature, range: 0...0.25, format: percentOf(0.25))
                        LabeledSlider("Scanlines", value: $settings.retro.scanlines, range: 0...1, format: percent)
                        LabeledSlider("Phosphor mask", value: $settings.retro.mask, range: 0...1, format: percent)
                        LabeledSlider("Vignette", value: $settings.retro.vignette, range: 0...1, format: percent)
                        Button("Reset CRT") { settings.retro = RetroEffect(enabled: true) }
                    }
                }

                Section("Audio") {
                    Toggle("Play capture audio", isOn: $settings.audioEnabled)
                    LabeledSlider("Volume", value: $settings.volume, range: 0...1, format: percent)
                        .disabled(!settings.audioEnabled)
                }

                Section("Source") {
                    LabeledContent("Device", value: capture.deviceName ?? "None")
                    if !capture.modes.isEmpty {
                        Picker("Format", selection: Binding(
                            get: { capture.activeMode },
                            set: { if let mode = $0 { capture.select(mode) } }
                        )) {
                            ForEach(capture.modes) { Text($0.label).tag(Optional($0)) }
                        }
                    }
                    Toggle("Test pattern", isOn: Binding(get: { capture.demoEnabled }, set: { capture.demoEnabled = $0 }))
                }
            }
            .navigationTitle("Lumen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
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
            }
            Slider(value: $value, in: range)
        }
    }
}
