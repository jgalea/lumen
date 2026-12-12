import SwiftUI

struct ControlsBar: View {
    let capture: CaptureManager
    @Bindable var settings: DisplaySettings
    let audio: AudioPassthrough
    let isRecording: Bool
    let isFrozen: Bool
    #if os(iOS)
    let pip: PictureInPicture
    #else
    let isFloating: Bool
    #endif
    let onSnapshot: () -> Void
    let onRecord: () -> Void
    let onFreeze: () -> Void
    #if os(iOS)
    let onPictureInPicture: () -> Void
    #else
    let onFloat: () -> Void
    #endif
    let onSettings: () -> Void
    @Environment(Store.self) private var store
    @Environment(\.showPaywall) private var showPaywall
    @Environment(\.dynamicTypeSize) private var typeSize

    private var isLive: Bool { capture.status == .running || capture.status == .demo }

    var body: some View {
        VStack {
            // Narrow windows in Split View and Slide Over drop the card name first, then fold the less used buttons into a menu.
            ViewThatFits(in: .horizontal) {
                topBar(showsName: true, folded: false)
                topBar(showsName: false, folded: false)
                topBar(showsName: false, folded: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, Self.topInset)

            Spacer()

            ViewThatFits(in: .horizontal) {
                brightnessRow(stacked: false)
                brightnessRow(stacked: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: typeSize.isAccessibilitySize ? AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous)) : AnyShape(Capsule()))
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        #if os(macOS)
        .buttonStyle(.borderless)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #endif
    }

    /// Pro tags sit above their icons, so the free bar needs headroom for them.
    private static func tagRoom(isPro: Bool) -> CGFloat {
        #if os(iOS)
        isPro ? 10 : 18
        #else
        10
        #endif
    }

    #if os(macOS)
    /// Clears the window's close, minimise and zoom buttons.
    private static let topInset: CGFloat = 34
    #else
    private static let topInset: CGFloat = 12
    #endif

    private var luminanceTrack: Binding<Float> {
        Binding(
            get: { LuminanceScale.position(for: settings.luminance, maximum: maxLuminance) },
            set: { settings.luminance = LuminanceScale.luminance(at: $0, maximum: maxLuminance) }
        )
    }

    private func brightnessRow(stacked: Bool) -> some View {
        let icon = Image(systemName: settings.luminance < 1 ? "sun.min" : "sun.max.fill")
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
        let slider = Slider(value: luminanceTrack, in: 0...1) { Text("Brightness") }
            .labelsHidden()
            .accessibilityValue(luminanceLabel)
            .frame(maxWidth: 320)
        let label = Text(luminanceLabel)
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityHidden(true)
        return Group {
            if stacked {
                VStack(spacing: 6) {
                    HStack(spacing: 12) { icon; label }
                    slider
                }
            } else {
                HStack(spacing: 12) { icon; slider; label }
            }
        }
    }

    private func topBar(showsName: Bool, folded: Bool) -> some View {
        HStack(spacing: folded ? 4 : 12) {
            if showsName {
                VStack(alignment: .leading, spacing: 2) {
                    Text(capture.deviceName ?? "No capture card")
                        .font(.headline)
                    if let mode = capture.activeMode {
                        Text(mode.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .fixedSize()
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                barButton(settings.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
                          label: settings.audioEnabled ? "Mute" : "Unmute") {
                    settings.audioEnabled.toggle()
                }
                if settings.audioEnabled && capture.status == .running {
                    AudioLevelMeter(audio: audio)
                        .frame(width: 6, height: 26)
                        .accessibilityHidden(true)
                }
            }
            if folded {
                recordButton
                Menu {
                    Button(isFrozen ? "Resume" : "Freeze Frame", systemImage: isFrozen ? "play.fill" : "pause.fill", action: onFreeze)
                        .disabled(!isLive)
                    Button("Screenshot", systemImage: "camera.fill", action: onSnapshot)
                        .disabled(!isLive)
                    #if os(iOS)
                    if PictureInPicture.isSupported {
                        Button(action: onPictureInPicture) {
                            Label(pipLabel, systemImage: pip.isActive ? "pip.exit" : "pip.enter")
                            if !store.isPro { Text("Lumen Pro") }
                        }
                        .disabled(!canUsePictureInPicture)
                    }
                    #else
                    Button(action: onFloat) {
                        Label(floatLabel, systemImage: isFloating ? "pin.slash" : "pin")
                        if !store.isPro { Text("Lumen Pro") }
                    }
                    #endif
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("More")
            } else {
                barButton(isFrozen ? "play.fill" : "pause.fill", label: isFrozen ? "Resume" : "Freeze frame", action: onFreeze)
                    .disabled(!isLive)
                barButton("camera.fill", label: "Screenshot", action: onSnapshot)
                    .disabled(!isLive)
                recordButton
                #if os(iOS)
                if PictureInPicture.isSupported {
                    barButton(pip.isActive ? "pip.exit" : "pip.enter", label: pipLabel, action: onPictureInPicture)
                        .disabled(!canUsePictureInPicture)
                        .proGated(.pictureInPicture, badge: true, then: onPictureInPicture)
                }
                #else
                barButton(isFloating ? "pin.fill" : "pin", label: floatLabel, action: onFloat)
                    .proGated(.pictureInPicture, badge: true, then: onFloat)
                #endif
            }
            toolsMenu
            barButton("slider.horizontal.3", label: "Settings", action: onSettings)
        }
        .padding(.horizontal, folded ? 8 : 16)
        .padding(.top, Self.tagRoom(isPro: store.isPro))
        .padding(.bottom, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var recordButton: some View {
        barButton(isRecording ? "stop.circle.fill" : "record.circle", label: isRecording ? "Stop recording" : "Record",
                  tint: isRecording ? .red : nil, action: onRecord)
            .disabled(!isLive && !isRecording)
            .proGated(.recording, badge: true, then: onRecord)
    }

    private var toolsMenu: some View {
        Menu {
            gatedToggle("Focus Peaking", systemImage: "scope", .focusPeaking, isOn: $settings.camera.peaking)
            gatedToggle("Zebras", systemImage: "line.diagonal", .zebras, isOn: $settings.camera.zebras)
            gatedToggle("False Colour", systemImage: "paintpalette", .falseColor, isOn: $settings.camera.falseColor)
            gatedToggle("Waveform", systemImage: "waveform.path.ecg", .waveform, isOn: $settings.camera.waveform)
            gatedToggle("Vectorscope", systemImage: "target", .vectorscope, isOn: $settings.camera.vectorscope)
            gatedToggle("Histogram", systemImage: "chart.bar", .histogram, isOn: $settings.camera.histogram)
            gatedToggle("Frame Guides", systemImage: "rectangle.dashed", .frameGuides, isOn: $settings.camera.guides)
            if store.isPro {
                Picker(selection: $settings.camera.desqueeze) {
                    ForEach(Desqueeze.allCases) { Text($0.label).tag($0) }
                } label: {
                    Label("De-squeeze", systemImage: "arrow.left.and.right")
                }
                .pickerStyle(.menu)
            } else {
                proButton("De-squeeze", systemImage: "arrow.left.and.right", .desqueeze)
            }
            gatedToggle("LUT", systemImage: "camera.filters", .luts, isOn: $settings.camera.lut)
                .disabled(store.isPro && settings.camera.lutName == nil)
        } label: {
            Image(systemName: "camera.aperture")
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("Camera tools")
    }

    /// Menu items can't carry the Pro tag's tap, so without Lumen Pro each tool is a button that opens the paywall.
    @ViewBuilder private func gatedToggle(_ title: String, systemImage: String, _ feature: ProFeature, isOn: Binding<Bool>) -> some View {
        if store.isPro {
            Toggle(isOn: isOn) { Label(title, systemImage: systemImage) }
        } else {
            proButton(title, systemImage: systemImage, feature) { isOn.wrappedValue = true }
        }
    }

    private func proButton(_ title: String, systemImage: String, _ feature: ProFeature, then unlock: (() -> Void)? = nil) -> some View {
        Button { showPaywall(feature, then: unlock) } label: {
            Label(title, systemImage: systemImage)
            Text("Lumen Pro")
        }
    }

    #if os(iOS)
    private var pipLabel: String { pip.isActive ? "Exit Picture in Picture" : "Picture in Picture" }
    private var canUsePictureInPicture: Bool { pip.isActive || (isLive && pip.isPossible) }
    #else
    private var floatLabel: String { isFloating ? "Stop Floating on Top" : "Float on Top" }
    #endif

    private var maxLuminance: Float { Screen.maxLuminance }

    private var luminanceLabel: String {
        if settings.luminance < 0.99 { return "Dim \(Int((settings.luminance * 100).rounded()))%" }
        if settings.luminance > 1.01 { return String(format: "HDR %.1f×", settings.luminance) }
        return "Normal"
    }

    private func barButton(_ symbol: String, label: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .tint(tint)
        .accessibilityLabel(label)
    }
}

/// Reads the level itself, so the ten updates a second redraw only the meter and not the bar's menus.
struct AudioLevelMeter: View {
    let audio: AudioPassthrough

    var body: some View {
        LevelMeter(level: audio.level)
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
            if status == .waitingForDevice || status == .denied {
                Button("Show Test Pattern", action: startDemo)
                    .buttonStyle(.bordered)
                    .padding(.top, 8)
            }
            if status == .denied, let url = URL(string: Self.privacySettings) {
                Button(Self.openSettingsTitle) { openURL(url) }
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
        case .denied: "Lumen reads the capture card as a camera. Turn on Camera for Lumen in \(Self.settingsName)."
        case .needsPermission, .idle: ""
        default: "Plug a USB-C HDMI capture card into the \(Self.device), then connect your console, camera or computer to it. The picture appears here automatically."
        }
    }

    #if os(macOS)
    private static let device = "Mac"
    private static let settingsName = "System Settings > Privacy & Security > Camera"
    private static let privacySettings = "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
    private static let openSettingsTitle = "Open System Settings"
    #else
    private static let device = "iPad"
    private static let settingsName = "Settings"
    private static let privacySettings = UIApplication.openSettingsURLString
    private static let openSettingsTitle = "Open Settings"
    #endif
}

struct NoSignalView: View {
    private let fixes: [(symbol: String, text: String)] = [
        ("gamecontroller", "If the source has an HDCP setting, turn it off."),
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
        var pictureInPicture: () -> Void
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
            shortcut("Picture in Picture", "p", action: actions.pictureInPicture)
            shortcut("Brighter", .upArrow, action: actions.brighter)
            shortcut("Dimmer", .downArrow, action: actions.dimmer)
            shortcut("Settings", ",", modifiers: .command, action: actions.settings)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func shortcut(_ title: String, _ key: KeyEquivalent, modifiers: EventModifiers = [], action: @escaping () -> Void) -> some View {
        Button(title, action: action).keyboardShortcut(key, modifiers: modifiers).accessibilityHidden(true)
    }
}
