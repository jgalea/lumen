import SwiftUI

/// Frame guides over the picture and the scale beside the waveform, which the renderer draws.
struct CameraOverlay: View {
    let tools: CameraTools
    /// The whole picture in this view's coordinates, as placed by the renderer.
    let picture: CGRect
    var waveformInset = WaveformLayout.baseBottomInset

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if tools.guides {
                    Canvas { context, _ in drawGuides(in: &context) }
                }
                if tools.waveform {
                    waveformScale(panel: WaveformLayout.panel(in: geo.size, bottomInset: waveformInset))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func frame(for line: FrameLine, in picture: CGRect) -> CGRect {
        guard let ratio = line.ratio else { return picture }
        var size = picture.size
        if size.width / size.height > ratio {
            size.width = size.height * ratio
        } else {
            size.height = size.width / ratio
        }
        return CGRect(x: picture.midX - size.width / 2, y: picture.midY - size.height / 2, width: size.width, height: size.height)
    }

    private func drawGuides(in context: inout GraphicsContext) {
        guard !picture.isNull, picture.width > 2, picture.height > 2 else { return }
        let frame = Self.frame(for: tools.frameLine, in: picture)

        func line(_ path: Path, opacity: Double = 0.9, width: CGFloat = 1, dash: [CGFloat] = []) {
            context.stroke(path, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: width + 2, dash: dash))
            context.stroke(path, with: .color(.white.opacity(opacity)), style: StrokeStyle(lineWidth: width, dash: dash))
        }

        if tools.frameLine != .off {
            var matte = Path(picture)
            matte.addRect(frame)
            context.fill(matte, with: .color(.black.opacity(0.5)), style: FillStyle(eoFill: true))
            line(Path(frame), width: 1.5)
        }
        if tools.safeAreas {
            line(Path(frame.insetBy(dx: frame.width * 0.05, dy: frame.height * 0.05)), opacity: 0.7)
            line(Path(frame.insetBy(dx: frame.width * 0.1, dy: frame.height * 0.1)), opacity: 0.7, dash: [6, 4])
        }
        if tools.thirds {
            var grid = Path()
            for k in 1...2 {
                let x = frame.minX + frame.width * CGFloat(k) / 3
                let y = frame.minY + frame.height * CGFloat(k) / 3
                grid.move(to: CGPoint(x: x, y: frame.minY))
                grid.addLine(to: CGPoint(x: x, y: frame.maxY))
                grid.move(to: CGPoint(x: frame.minX, y: y))
                grid.addLine(to: CGPoint(x: frame.maxX, y: y))
            }
            line(grid, opacity: 0.5)
        }
        if tools.centreCross {
            let arm = min(frame.width, frame.height) * 0.04
            var cross = Path()
            cross.move(to: CGPoint(x: frame.midX - arm, y: frame.midY))
            cross.addLine(to: CGPoint(x: frame.midX + arm, y: frame.midY))
            cross.move(to: CGPoint(x: frame.midX, y: frame.midY - arm))
            cross.addLine(to: CGPoint(x: frame.midX, y: frame.midY + arm))
            line(cross, width: 1.5)
        }
    }

    private func waveformScale(panel: CGRect) -> some View {
        ForEach([0, 50, 100], id: \.self) { ire in
            Text("\(ire)")
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.6))
                .fixedSize()
                .position(x: panel.minX + 12, y: panel.maxY - WaveformLayout.position(of: Float(ire) / 100) * panel.height - 7)
        }
    }
}

/// The false-colour bands, as a key in Settings.
struct FalseColorLegend: View {
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(Array(FalseColor.bands.enumerated()), id: \.offset) { i, band in
                if let c = band.rgb {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z)))
                            .frame(width: 18, height: 12)
                        Text("\(range(i)) \(band.name)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func range(_ i: Int) -> String {
        let bands = FalseColor.bands
        func pct(_ v: Float) -> String { v.rounded() == v ? "\(Int(v))" : String(format: "%.1f", v) }
        if i == 0 { return "<\(pct(bands[0].below))%" }
        let from = bands[i - 1].below
        return bands[i].below.isFinite ? "\(pct(from))–\(pct(bands[i].below))%" : "\(pct(from))%+"
    }
}
