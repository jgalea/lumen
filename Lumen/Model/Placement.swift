import CoreGraphics

enum ScaleMode: String, CaseIterable, Codable, Identifiable {
    case fit, fill, stretch, integer

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: "Fit"
        case .fill: "Fill"
        case .stretch: "Stretch"
        case .integer: "Pixel Perfect"
        }
    }
}

/// Crop, aspect override and the viewer's pinch-zoom, applied on top of the scale mode.
struct Framing: Equatable {
    /// The part of the source that holds picture (0...1), with black bars outside it.
    var content = CGRect(x: 0, y: 0, width: 1, height: 1)
    var aspect: CGFloat?
    /// Horizontal stretch for anamorphic lenses.
    var desqueeze: CGFloat = 1
    var crop: CGFloat = 0
    var zoom: CGFloat = 1
    /// Offset of the zoomed picture as a fraction of the container size.
    var pan: CGPoint = .zero

    static let maxCrop: CGFloat = 0.2
    static let maxZoom: CGFloat = 8
}

/// Where the source lands in the drawable (pixels) and which part of the source is shown (0...1 UV).
struct Placement: Equatable {
    var dest: CGRect
    var uv: CGRect

    static func compute(source: CGSize, container: CGSize, mode: ScaleMode, framing: Framing = Framing()) -> Placement {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let bounds = CGRect(origin: .zero, size: container)
        guard source.width > 0, source.height > 0, container.width > 0, container.height > 0 else {
            return Placement(dest: bounds, uv: full)
        }
        let area = contentArea(framing)
        let crop = min(max(framing.crop, 0), Framing.maxCrop)
        let keep = 1 - 2 * crop
        var shown = CGSize(width: source.width * area.width * keep, height: source.height * area.height * keep)
        if let ratio = framing.aspect, ratio > 0 { shown.width = shown.height * ratio }
        if framing.desqueeze > 0 { shown.width *= framing.desqueeze }

        var base = scaled(source: shown, container: container, mode: mode)
        base.uv = CGRect(x: area.minX + (crop + base.uv.minX * keep) * area.width,
                         y: area.minY + (crop + base.uv.minY * keep) * area.height,
                         width: base.uv.width * keep * area.width,
                         height: base.uv.height * keep * area.height)

        let zoom = min(max(framing.zoom, 1), Framing.maxZoom)
        guard zoom > 1.001 else { return base }

        let pan = clampedPan(framing.pan, zoom: zoom, dest: base.dest, container: container)
        let cx = container.width / 2, cy = container.height / 2
        let content = CGRect(x: cx + (base.dest.minX - cx) * zoom + pan.x * container.width,
                             y: cy + (base.dest.minY - cy) * zoom + pan.y * container.height,
                             width: base.dest.width * zoom, height: base.dest.height * zoom)
        let visible = content.intersection(bounds)
        guard !visible.isNull, visible.width > 0, visible.height > 0 else { return base }

        let uv = CGRect(x: base.uv.minX + (visible.minX - content.minX) / content.width * base.uv.width,
                        y: base.uv.minY + (visible.minY - content.minY) / content.height * base.uv.height,
                        width: visible.width / content.width * base.uv.width,
                        height: visible.height / content.height * base.uv.height)
        return Placement(dest: visible, uv: uv)
    }

    /// The whole framed picture in the container, including any part that zoom or Fill pushes past the edges.
    static func pictureRect(source: CGSize, container: CGSize, mode: ScaleMode, framing: Framing = Framing()) -> CGRect {
        guard source.width > 0, source.height > 0, container.width > 0, container.height > 0 else { return .null }
        let p = compute(source: source, container: container, mode: mode, framing: framing)
        guard p.uv.width > 0, p.uv.height > 0 else { return .null }
        let area = contentArea(framing)
        let crop = min(max(framing.crop, 0), Framing.maxCrop)
        let picture = area.insetBy(dx: crop * area.width, dy: crop * area.height)
        let sx = p.dest.width / p.uv.width, sy = p.dest.height / p.uv.height
        return CGRect(x: p.dest.minX + (picture.minX - p.uv.minX) * sx,
                      y: p.dest.minY + (picture.minY - p.uv.minY) * sy,
                      width: picture.width * sx, height: picture.height * sy)
    }

    /// The picture rect in points for a container measured in points, worked out at the drawable's pixel size like the
    /// renderer does. Pixel Perfect picks its whole-number scale from pixels, so working in points picks a different one.
    static func pictureRect(source: CGSize, container: CGSize, scale: CGFloat, mode: ScaleMode, framing: Framing = Framing()) -> CGRect {
        let s = max(scale, 1)
        let pixels = CGSize(width: (container.width * s).rounded(), height: (container.height * s).rounded())
        let r = pictureRect(source: source, container: pixels, mode: mode, framing: framing)
        guard !r.isNull else { return r }
        return CGRect(x: r.minX / s, y: r.minY / s, width: r.width / s, height: r.height / s)
    }

    private static func contentArea(_ framing: Framing) -> CGRect {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let area = framing.content.standardized.intersection(full)
        return area.isNull || area.width <= 0 || area.height <= 0 ? full : area
    }

    /// Keeps a zoomed picture covering the screen on any axis where it is larger than the screen, and centred otherwise.
    static func clampedPan(_ pan: CGPoint, zoom: CGFloat, dest: CGRect, container: CGSize) -> CGPoint {
        func axis(_ p: CGFloat, minEdge: CGFloat, length: CGFloat, total: CGFloat) -> CGFloat {
            let c = total / 2
            let lo = c + (minEdge - c) * zoom
            let hi = lo + length * zoom
            guard hi - lo > total else { return 0 }
            let px = min(max(p * total, total - hi), -lo)
            return px / total
        }
        guard container.width > 0, container.height > 0 else { return .zero }
        return CGPoint(x: axis(pan.x, minEdge: dest.minX, length: dest.width, total: container.width),
                       y: axis(pan.y, minEdge: dest.minY, length: dest.height, total: container.height))
    }

    private static func scaled(source: CGSize, container: CGSize, mode: ScaleMode) -> Placement {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let bounds = CGRect(origin: .zero, size: container)
        let sx = container.width / source.width
        let sy = container.height / source.height

        switch mode {
        case .stretch:
            return Placement(dest: bounds, uv: full)
        case .fit:
            return centered(source: source, scale: min(sx, sy), container: container)
        case .integer:
            let k = floor(min(sx, sy))
            return k >= 1
                ? centered(source: source, scale: k, container: container)
                : centered(source: source, scale: min(sx, sy), container: container)
        case .fill:
            let s = max(sx, sy)
            let visibleW = container.width / s / source.width
            let visibleH = container.height / s / source.height
            let uv = CGRect(x: (1 - visibleW) / 2, y: (1 - visibleH) / 2, width: visibleW, height: visibleH)
            return Placement(dest: bounds, uv: uv)
        }
    }

    private static func centered(source: CGSize, scale: CGFloat, container: CGSize) -> Placement {
        let w = (source.width * scale).rounded()
        let h = (source.height * scale).rounded()
        let dest = CGRect(x: ((container.width - w) / 2).rounded(.down),
                          y: ((container.height - h) / 2).rounded(.down),
                          width: w, height: h)
        return Placement(dest: dest, uv: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
