import SwiftUI

struct ControlsBar: View {
    let capture: CaptureManager
    @Bindable var settings: DisplaySettings
    let audioLevel: Float
    let isRecording: Bool
    let isFrozen: Bool
    let onSnapshot: () -> Void
    let onRecord: () -> Void
    let onFreeze: () -> Void
    let onSettings: () -> Void

    private var isLive: Bool { capture.status == .running || capture.status == .demo }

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
                HStack(spacing: 2) {
                    barButton(settings.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                              label: settings.audioEnabled ? "Mute" : "Unmute") {
                        settings.audioEnabled.toggle()
                    }
                    if settings.audioEnabled && capture.status == .running {
                        LevelMeter(level: audioLevel)
                            .frame(width: 6, height: 26)
                            .accessibilityHidden(true)
                    }
                }
                barButton(isFrozen ? "play.fill" : "pause.fill", label: isFrozen ? "Resume" : "Freeze frame", action: onFreeze)
                    .disabled(!isLive)
                barButton("camera.fill", label: "Screenshot", action: onSnapshot)
                    .disabled(!isLive)
                barButton(isRecording ? "stop.circle.fill" : "record.circle", label: isRecording ? "Stop recording" : "Record",
                          tint: isRecording ? .red : nil, action: onRecord)
                    .disabled(!isLive && !isRecording)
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

    private func barButton(_ symbol: String, label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 44, height: 44)
        }
        .tint(tint)
        .accessibilityLabel(label)
    }
}

struct LevelMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Capsule().fill(.white.opacity(0.15))
                Capsule()
                    .fill(level > 0.9 ? Color.orange : Color.green)
                    .frame(height: geo.size.height * CGFloat(min(1, max(0, level))))
            }
        }
        .animation(.linear(duration: 0.1), value: level)
    }
}

struct EmptyStateView: View {
    let status: CaptureManager.Status
    let startDemo: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: status == .denied ? "video.slash" : "cable.connector.horizontal")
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
            if status == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(url) }
                    .buttonStyle(.borderedProminent)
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

struct NoSignalView: View {
    private let fixes: [(symbol: String, text: String)] = [
        ("gamecontroller", "PlayStation: turn off HDCP. PS5: Settings > System > HDMI > Enable HDCP. PS4: Settings > System > Enable HDCP."),
        ("cable.connector", "Check the HDMI cable is pushed in at both ends and the source is on."),
        ("tv", "Some sources need 1080p or lower."),
        ("lock.shield", "Streaming apps such as Netflix block capture."),
    ]

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "video.slash")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("No picture from the card")
                .font(.title2.weight(.semibold))
            VStack(alignment: .leading, spacing: 10) {
                ForEach(fixes, id: \.symbol) { fix in
                    Label {
                        Text(fix.text)
                    } icon: {
                        Image(systemName: fix.symbol).frame(width: 24)
                    }
                }
            }
            .font(.body)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 460, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 96)
        .allowsHitTesting(false)
    }
}

/// Hardware keyboard shortcuts. The buttons are invisible but stay in the hierarchy so the keys work with the controls hidden.
struct KeyboardShortcuts: View {
    struct Actions {
        var snapshot: () -> Void
        var record: () -> Void
        var freeze: () -> Void
        var mute: () -> Void
        var cycleScale: () -> Void
        var toggleStats: () -> Void
        var toggleGameMode: () -> Void
        var resetZoom: () -> Void
        var brighter: () -> Void
        var dimmer: () -> Void
        var settings: () -> Void
    }

    let actions: Actions

    var body: some View {
        ZStack {
            shortcut("Screenshot", "s", action: actions.snapshot)
            shortcut("Record", "r", action: actions.record)
            shortcut("Freeze Frame", .space, action: actions.freeze)
            shortcut("Mute", "m", action: actions.mute)
            shortcut("Cycle Scaling", "z", action: actions.cycleScale)
            shortcut("Show Stats", "i", action: actions.toggleStats)
            shortcut("Game Mode", "g", action: actions.toggleGameMode)
            shortcut("Reset Zoom", "0", action: actions.resetZoom)
            shortcut("Brighter", .upArrow, action: actions.brighter)
            shortcut("Dimmer", .downArrow, action: actions.dimmer)
            shortcut("Settings", ",", modifiers: .command, action: actions.settings)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func shortcut(_ title: String, _ key: KeyEquivalent, modifiers: EventModifiers = [], action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: modifiers)
    }
}
