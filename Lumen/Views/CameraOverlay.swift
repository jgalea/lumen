import SwiftUI

/// Frame guides over the picture and the graticules and labels on the scopes, whose traces the renderer draws.
struct CameraOverlay: View {
    let tools: CameraTools
    /// The whole picture in this view's coordinates, as placed by the renderer.
    let picture: CGRect
    var insets = ScopeInsets()

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                if tools.guides {
                    Canvas { context, _ in drawGuides(in: &context) }
                }
                let panels = ScopeLayout.panels(tools.activeScopes, in: geo.size, insets: insets)
                if let panel = panels[.waveform] {
                    waveformScale(panel: panel)
                }
                if let panel = panels[.vectorscope] {
                    Canvas { context, _ in drawVectorscope(in: &context, panel: panel) }
                }
                if let panel = panels[.histogram] {
                    Canvas { context, _ in drawHistogramScale(in: &context, panel: panel) }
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

    private static let scopeLabel = Font.system(size: 8, weight: .semibold)

    private func drawVectorscope(in context: inout GraphicsContext, panel: CGRect) {
        let centre = CGPoint(x: panel.midX, y: panel.midY)
        let unit = panel.width / CGFloat(2 * ScopeMath.vectorExtent)
        let ink = Color.white

        func line(_ from: CGPoint, _ to: CGPoint, _ opacity: Double, width: CGFloat = 0.75, color: Color = ink) {
            var path = Path()
            path.move(to: from)
            path.addLine(to: to)
            context.stroke(path, with: .color(color.opacity(opacity)), lineWidth: width)
        }
        func circle(_ radius: CGFloat, _ opacity: Double) {
            let rect = CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
            context.stroke(Path(ellipseIn: rect), with: .color(ink.opacity(opacity)), lineWidth: 0.75)
        }

        line(CGPoint(x: panel.minX, y: centre.y), CGPoint(x: panel.maxX, y: centre.y), 0.16)
        line(CGPoint(x: centre.x, y: panel.minY), CGPoint(x: centre.x, y: panel.maxY), 0.16)
        circle(unit * 0.5, 0.34)
        circle(unit * 0.25, 0.16)
        // Degree ticks around the outer ring, longer every 30 degrees.
        for deg in stride(from: 0, to: 360, by: 10) {
            let a = Double(deg) * .pi / 180
            let long = deg % 30 == 0
            let inner = unit * 0.5 - (long ? 5 : 2.5)
            let outer = unit * 0.5
            line(CGPoint(x: centre.x + inner * cos(a), y: centre.y - inner * sin(a)),
                 CGPoint(x: centre.x + outer * cos(a), y: centre.y - outer * sin(a)), long ? 0.5 : 0.3)
        }

        let skin = Double(ScopeMath.skinAngle) * .pi / 180
        let skinEnd = CGPoint(x: centre.x + unit * 0.5 * cos(skin), y: centre.y - unit * 0.5 * sin(skin))
        line(centre, skinEnd, 0.85, width: 1, color: Color(red: 1, green: 0.78, blue: 0.45))

        let half = max(2.5, unit * 0.026)
        let labelled = panel.width >= 110
        for bar in ScopeMath.bars75 {
            let c = ScopeMath.chroma(r: bar.r, g: bar.g, b: bar.b)
            let p = ScopeMath.vectorPoint(cb: c.cb, cr: c.cr)
            let at = CGPoint(x: panel.minX + p.x * panel.width, y: panel.minY + p.y * panel.height)
            context.stroke(Path(CGRect(x: at.x - half, y: at.y - half, width: half * 2, height: half * 2)),
                           with: .color(ink.opacity(0.85)), lineWidth: 0.75)
            guard labelled else { continue }
            let dx = at.x - centre.x, dy = at.y - centre.y
            let d = max(1, hypot(dx, dy))
            let pad = half + 7
            context.draw(Text(bar.name).font(Self.scopeLabel).foregroundColor(ink.opacity(0.7)),
                         at: CGPoint(x: at.x + dx / d * pad, y: at.y + dy / d * pad))
        }
        if panel.width >= 150 {
            context.draw(Text("SKIN").font(Self.scopeLabel).foregroundColor(Color(red: 1, green: 0.78, blue: 0.45).opacity(0.85)),
                         at: CGPoint(x: skinEnd.x - 12, y: skinEnd.y - 8))
        }
    }

    private func drawHistogramScale(in context: inout GraphicsContext, panel: CGRect) {
        let strip = ScopeRenderer.labelStrip
        let marks = panel.width >= 150 ? [0, 25, 50, 75, 100] : [0, 50, 100]
        for mark in marks {
            let x = panel.minX + panel.width * CGFloat(mark) / 100
            let anchor: UnitPoint = mark == 0 ? .leading : (mark == 100 ? .trailing : .center)
            let inset: CGFloat = mark == 0 ? 3 : (mark == 100 ? -3 : 0)
            context.draw(Text("\(mark)").font(Self.scopeLabel.monospacedDigit()).foregroundColor(.white.opacity(0.6)),
                         at: CGPoint(x: x + inset, y: panel.maxY - strip / 2), anchor: anchor)
        }
        if panel.width >= 150 {
            let letters: [(String, Color)] = [("Y", .white), ("R", Color(red: 1, green: 0.4, blue: 0.4)),
                                              ("G", Color(red: 0.4, green: 1, blue: 0.45)), ("B", Color(red: 0.45, green: 0.65, blue: 1))]
            for (i, item) in letters.enumerated() {
                context.draw(Text(item.0).font(Self.scopeLabel).foregroundColor(item.1.opacity(0.85)),
                             at: CGPoint(x: panel.minX + 20 + CGFloat(i) * 10, y: panel.minY + 8))
            }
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
