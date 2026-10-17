import SwiftUI

struct ControlsBar: View {
    let capture: CaptureManager
    @Bindable var settings: DisplaySettings
    let onSnapshot: () -> Void
    let onSettings: () -> Void

    var body: some View {
        VStack {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(capture.deviceName ?? "No capture card")
                        .font(.headline)
                    if let mode = capture.activeMode {
                        Text(mode.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                barButton(settings.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                          label: settings.audioEnabled ? "Mute" : "Unmute") {
                    settings.audioEnabled.toggle()
                }
                barButton("camera.fill", label: "Screenshot", action: onSnapshot)
                    .disabled(capture.status != .running && capture.status != .demo)
                barButton("slider.horizontal.3", label: "Settings", action: onSettings)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.top, 12)

            Spacer()

            HStack(spacing: 12) {
                Image(systemName: settings.luminance < 1 ? "sun.min" : "sun.max.fill")
                    .foregroundStyle(.secondary)
                Slider(value: $settings.luminance, in: 0.05...max(1, maxLuminance))
                    .frame(maxWidth: 320)
                Text(luminanceLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.bottom, 24)
        }
    }

    private var maxLuminance: Float {
        let screen = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.screen
        return Float(screen?.potentialEDRHeadroom ?? 1)
    }

    private var luminanceLabel: String {
        if settings.luminance < 0.99 { return "Dim \(Int((settings.luminance * 100).rounded()))%" }
        if settings.luminance > 1.01 { return String(format: "HDR %.1f×", settings.luminance) }
        return "Normal"
    }

    private func barButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
        }
        .accessibilityLabel(label)
    }
}

struct EmptyStateView: View {
    let status: CaptureManager.Status
    let startDemo: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "cable.connector.horizontal")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.title2.weight(.semibold))
            Text(message)
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
            if status == .waitingForDevice {
                Button("Show Test Pattern", action: startDemo)
                    .buttonStyle(.bordered)
                    .padding(.top, 8)
            }
        }
        .padding(32)
    }

    private var title: String {
        switch status {
        case .denied: "Camera access is off"
        case .needsPermission, .idle: "Starting…"
        default: "Connect a capture card"
        }
    }

    private var message: String {
        switch status {
        case .denied: "Lumen reads the capture card as a camera. Turn on Camera for Lumen in Settings."
        case .needsPermission, .idle: ""
        default: "Plug a USB-C HDMI capture card into the iPad, then connect your console, camera or computer to it. The picture appears here automatically."
        }
    }
}
