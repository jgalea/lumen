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

/// Where the source lands in the drawable (pixels) and which part of the source is shown (0...1 UV).
struct Placement: Equatable {
    var dest: CGRect
    var uv: CGRect

    static func compute(source: CGSize, container: CGSize, mode: ScaleMode) -> Placement {
        let full = CGRect(x: 0, y: 0, width: 1, height: 1)
        let bounds = CGRect(origin: .zero, size: container)
        guard source.width > 0, source.height > 0, container.width > 0, container.height > 0 else {
            return Placement(dest: bounds, uv: full)
        }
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
