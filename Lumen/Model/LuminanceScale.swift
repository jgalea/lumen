import Foundation

/// Maps the brightness slider's 0...1 track to a luminance. Dimming takes the left half and the HDR range the right half, so Normal sits in the middle on a screen with headroom.
enum LuminanceScale {
    static let minimum: Float = 0.05

    static func position(for luminance: Float, maximum: Float) -> Float {
        let l = min(max(luminance, minimum), max(1, maximum))
        guard maximum > 1 else { return (l - minimum) / (1 - minimum) }
        if l <= 1 { return 0.5 * (l - minimum) / (1 - minimum) }
        return 0.5 + 0.5 * (l - 1) / (maximum - 1)
    }

    static func luminance(at position: Float, maximum: Float) -> Float {
        let p = min(max(position, 0), 1)
        guard maximum > 1 else { return minimum + p * (1 - minimum) }
        if p <= 0.5 { return minimum + (p / 0.5) * (1 - minimum) }
        return 1 + ((p - 0.5) / 0.5) * (maximum - 1)
    }
}
