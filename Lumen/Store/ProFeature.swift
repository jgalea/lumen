import Foundation

/// What Lumen Pro adds. Each raw value is the line the paywall shows, so marking something Pro is one new case.
enum ProFeature: String, CaseIterable, Identifiable {
    case effects = "CRT, composite video and LCD effects"
    case looks = "Every built-in look"
    case savedLooks = "Save your own looks"
    case recording = "Video recording with the card's sound"
    case pictureInPicture = "Picture in Picture over other apps"
    case externalDisplay = "Full-screen picture on an external display"

    var id: String { rawValue }

    /// Launch presets that switch on a Pro feature.
    static func required(forPreset preset: String) -> ProFeature? {
        switch preset {
        case "retro", "lcd", "aperture", "slot", "shadow", "composite", "handheldcolors": .effects
        case "arcade", "livingroom", "colourhandheld": .looks
        case "pip": .pictureInPicture
        default: nil
        }
    }
}

extension Look {
    /// The look as drawn without Lumen Pro. Pro effects stay saved, so they come back after a purchase.
    func allowed(isPro: Bool) -> Look {
        guard !isPro else { return self }
        var look = self
        look.retro.enabled = false
        look.lcd.enabled = false
        look.composite.enabled = false
        return look
    }
}

extension SavedLook {
    static let free = builtIn[0].id

    var proFeature: ProFeature? {
        if id == Self.free { return nil }
        return Self.builtIn.contains { $0.id == id } ? .looks : .savedLooks
    }
}
