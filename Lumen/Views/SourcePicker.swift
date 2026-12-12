import SwiftUI

struct SourcePicker: View {
    let capture: CaptureManager
    #if DEBUG
    @State private var listed = false
    #endif

    static func isChoosable(_ sources: [CaptureSource]) -> Bool { sources.count > 1 }

    private var title: some View {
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

    private var choices: some View {
        ForEach(capture.sources) { source in
            Button {
                capture.select(source)
            } label: {
                if source.id == capture.source?.id {
                    Label(source.name, systemImage: "checkmark")
                } else {
                    Text(source.name)
                }
            }
        }
    }

    var body: some View {
        if Self.isChoosable(capture.sources) {
            Menu {
                choices
            } label: {
                HStack(spacing: 6) {
                    title
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel("Capture source")
            .accessibilityValue(capture.deviceName ?? "None")
            #if DEBUG
            .overlay(alignment: .topLeading) {
                if listed {
                    VStack(alignment: .leading, spacing: 14) { choices }
                        .padding(16)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .fixedSize()
                        .offset(y: 56)
                }
            }
            .task {
                listed = UserDefaults.standard.bool(forKey: "LumenShowSourceList")
            }
            #endif
        } else {
            title
        }
    }
}
