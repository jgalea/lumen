import SwiftUI

/// The Recording section of Settings: whether recordings keep the look, and the format with its size per minute.
struct RecordingSettingsSection: View {
    @Bindable var settings: DisplaySettings
    let mode: VideoMode?
    @Environment(Store.self) private var store

    private var codec: Binding<RecordingCodec> {
        Binding(get: { settings.recordingCodec.resolved() }, set: { settings.recordingCodec = $0 })
    }

    var body: some View {
        Section {
            Toggle("Record with look", isOn: $settings.recordWithLook)
                .proGated(.recording)
            if RecordingCodec.available.count > 1 {
                Picker("Format", selection: codec) {
                    ForEach(RecordingCodec.available) { codec in
                        Text("\(codec.label) · \(codec.storageText(width: frame.width, height: frame.height, fps: frame.fps))").tag(codec)
                    }
                }
                .proGated(.recording)
            }
        } header: {
            Text("Recording")
        } footer: {
            Text(footer)
        }
    }

    private var keepsLook: Bool { settings.recordWithLook && config.recorded.changesPicture }

    private var config: RenderConfig {
        RenderConfig(look: settings.look.allowed(isPro: store.isPro), camera: settings.camera.allowed(isPro: store.isPro),
                     flipHorizontal: settings.flipHorizontal, flipVertical: settings.flipVertical)
    }

    /// The size and rate a recording would have now: the drawn frame with a look, the source's own frame without.
    private var frame: (width: Int, height: Int, fps: Double) {
        let width = Int(mode?.width ?? 1920), height = Int(mode?.height ?? 1080)
        let fps = mode?.fps ?? 60
        guard keepsLook else { return (width, height, fps) }
        let drawn = RecordRenderer.size(source: CGSize(width: width, height: height), config: config, content: BarDetector.full)
        return (drawn.width, drawn.height, fps)
    }

    private var footer: String {
        var text = settings.recordWithLook
            ? "Recordings keep the look, picture adjustments and LUT. Peaking, zebras, false colour, the waveform and frame guides stay on screen only."
            : "Recordings keep the camera's own picture."
        if RecordingCodec.available.count > 1 {
            text += " Sizes are for \(frame.width)×\(frame.height) at \(Int(frame.fps.rounded())) fps; HEVC sizes vary with the picture."
        }
        return text
    }
}
