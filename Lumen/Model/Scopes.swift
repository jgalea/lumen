import CoreGraphics

enum Scope: CaseIterable, Hashable {
    case waveform, vectorscope, histogram

    /// Panel width as a multiple of its height, so every scope in a row shares one height.
    var aspect: CGFloat {
        switch self {
        case .waveform, .histogram: 2
        case .vectorscope: 1
        }
    }
}

/// Space the controls take at the top and bottom of the screen, which the scopes keep clear of.
struct ScopeInsets: Equatable {
    var top: CGFloat = 136
    var bottom: CGFloat = 116

    #if os(macOS)
    private static let topBase: CGFloat = 106
    #else
    private static let topBase: CGFloat = 84
    #endif

    /// `barGrowth` is how much the controls bar along the top has grown past its normal icon size with the text size,
    /// and `brightnessGrowth` how much the brightness bar along the bottom has. At accessibility sizes the brightness
    /// bar can stack its label above the slider.
    init(barGrowth: CGFloat, brightnessGrowth: CGFloat = 0, accessibilitySize: Bool) {
        top = Self.topBase + max(0, barGrowth) + 44
        bottom = 116 + max(0, brightnessGrowth) + (accessibilitySize ? 48 : 0)
    }

    init() {}
}

/// Where each scope sits: tiled along the bottom-left, wrapping upwards, clear of the controls above and below.
enum ScopeLayout {
    static let margin: CGFloat = 20
    static let gap: CGFloat = 12
    static let maxHeight: CGFloat = 200
    /// Below this a scope can't be read, so it's dropped instead.
    static let minHeight: CGFloat = 110

    static func panels(_ scopes: [Scope], in container: CGSize, insets: ScopeInsets) -> [Scope: CGRect] {
        let wanted = Scope.allCases.filter(scopes.contains)
        guard !wanted.isEmpty, container.width > 0, container.height > 0 else { return [:] }
        let availableWidth = container.width - margin * 2
        let availableHeight = container.height - insets.top - insets.bottom
        guard availableWidth > 0, availableHeight > 0 else { return [:] }

        var shown = wanted
        while !shown.isEmpty {
            // The tallest layout that fits, unless a single-row one is nearly as tall: fewer rows cover less of the picture.
            var best: (h: CGFloat, frames: [(Scope, CGRect)])?
            var tidy: (h: CGFloat, frames: [(Scope, CGRect)])?
            var h = min(maxHeight, availableHeight, max(minHeight, container.height * 0.3))
            while h >= minHeight {
                if let frames = flow(shown, height: h, width: availableWidth, availableHeight: availableHeight) {
                    if best == nil { best = (h, frames) }
                    if tidy == nil, Set(frames.map { $0.1.minY }).count == 1 { tidy = (h, frames) }
                }
                h -= 2
            }
            if let best {
                let chosen = tidy.flatMap { $0.h >= best.h * 0.75 ? $0 : nil } ?? best
                let bottom = container.height - insets.bottom
                var result: [Scope: CGRect] = [:]
                for (scope, f) in chosen.frames {
                    result[scope] = CGRect(x: margin + f.minX, y: bottom - f.maxY, width: f.width, height: f.height)
                }
                return result
            }
            shown.removeLast()
        }
        return [:]
    }

    /// Lays panels of one height out left to right, wrapping when a row is full. Frames are measured from the bottom-left.
    private static func flow(_ scopes: [Scope], height: CGFloat, width: CGFloat, availableHeight: CGFloat) -> [(Scope, CGRect)]? {
        var frames: [(Scope, CGRect)] = []
        var x: CGFloat = 0
        var row = 0
        for scope in scopes {
            let w = (height * scope.aspect).rounded()
            if w > width { return nil }
            if x > 0, x + w > width {
                x = 0
                row += 1
            }
            frames.append((scope, CGRect(x: x, y: CGFloat(row) * (height + gap), width: w, height: height)))
            x += w + gap
        }
        let used = CGFloat(row + 1) * height + CGFloat(row) * gap
        return used <= availableHeight ? frames : nil
    }
}

/// The scope maths the shaders implement, kept here so it can be checked against known values.
enum ScopeMath {
    /// Half-width of the vectorscope's square, in Cb/Cr units. Full-saturation primaries reach 0.5.
    static let vectorExtent: Float = 0.55
    static let vectorSize = 256
    static let histogramBins = 256

    /// Rec.709 Cb and Cr of a gamma-coded RGB colour, each -0.5...0.5.
    static func chroma(r: Float, g: Float, b: Float) -> (cb: Float, cr: Float) {
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return ((b - y) / 1.8556, (r - y) / 1.5748)
    }

    /// Grid cell of a Cb/Cr pair, with row 0 at the top (Cr positive).
    static func vectorCell(cb: Float, cr: Float) -> (x: Int, y: Int) {
        func cell(_ v: Float) -> Int { min(max(Int((v / (2 * vectorExtent) + 0.5) * Float(vectorSize)), 0), vectorSize - 1) }
        return (cell(cb), vectorSize - 1 - cell(cr))
    }

    /// Where a colour sits in the vectorscope, as a fraction of the panel from the top-left.
    static func vectorPoint(cb: Float, cr: Float) -> CGPoint {
        CGPoint(x: CGFloat(cb / (2 * vectorExtent) + 0.5), y: CGFloat(0.5 - cr / (2 * vectorExtent)))
    }

    /// 8-bit code of a video signal as a 0...1 fraction of the range it spans: 16...235 for video range, 0...255 for full.
    static func level(code: Int, videoRange: Bool) -> Float {
        videoRange ? (Float(code) - 16) / 219 : Float(code) / 255
    }

    static func histogramBin(level: Float) -> Int {
        min(max(Int((level * Float(histogramBins - 1)).rounded()), 0), histogramBins - 1)
    }

    static func isClippedLow(_ level: Float) -> Bool { level < 0.5 / 255 }
    static func isClippedHigh(_ level: Float) -> Bool { level > 1 - 0.5 / 255 }

    /// Fraction of samples at an end of the range above which its clipping indicator lights.
    static let clipThreshold: Float = 0.005

    /// 75% colour bars: white, yellow, cyan, green, magenta, red, blue.
    static let bars75: [(name: String, r: Float, g: Float, b: Float)] = [
        ("YL", 0.75, 0.75, 0), ("CY", 0, 0.75, 0.75), ("G", 0, 0.75, 0),
        ("MG", 0.75, 0, 0.75), ("R", 0.75, 0, 0), ("B", 0, 0, 0.75),
    ]

    /// Direction of the skin-tone line, in degrees anticlockwise from +Cb.
    static let skinAngle: Float = 123
}
