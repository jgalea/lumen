import Foundation

/// What Lumen Pro adds. Each raw value is the line the paywall shows, so marking something Pro is one new case.
enum ProFeature: String, CaseIterable, Identifiable {
    case effects = "CRT, composite video and LCD effects"
    case looks = "Every built-in look"
    case savedLooks = "Save your own looks"
    case recording = "Video recording with the card's sound"
    case pictureInPicture = "Picture in Picture over other apps"
    case externalDisplay = "Full-screen picture on an external display"
    case focusPeaking = "Focus peaking in your choice of colour"
    case zebras = "Zebras at an exposure level you set"
    case falseColor = "False colour exposure map"
    case waveform = "Luma waveform"
    case vectorscope = "Vectorscope with skin-tone line"
    case histogram = "RGB histogram with clipping markers"
    case frameGuides = "Frame lines, centre cross, thirds and safe areas"
    case desqueeze = "Anamorphic de-squeeze"
    case luts = "3D LUTs from .cube files"

    var id: String { rawValue }

    /// What this platform offers: the Mac floats its window on top instead of Picture in Picture and has no external display output.
    static var available: [ProFeature] {
        #if os(macOS)
        allCases.filter { $0 != .externalDisplay }
        #else
        allCases
        #endif
    }

    var title: String {
        #if os(macOS)
        if self == .pictureInPicture { return "Float on Top, above other windows" }
        #endif
        return rawValue
    }

    /// Launch presets that switch on a Pro feature.
    static func required(forPreset preset: String) -> ProFeature? {
        switch preset {
        case "retro", "lcd", "aperture", "slot", "shadow", "composite", "handheldcolors": .effects
        case "arcade", "livingroom", "colourhandheld": .looks
        case "pip": .pictureInPicture
        case "peaking": .focusPeaking
        case "zebras": .zebras
        case "falsecolor": .falseColor
        case "waveform": .waveform
        case "vectorscope": .vectorscope
        case "histogram": .histogram
        case "guides": .frameGuides
        case "desqueeze": .desqueeze
        case "lut": .luts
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

extension CameraTools {
    /// The camera tools as used without Lumen Pro: all off. The saved choices stay, so they come back after a purchase.
    func allowed(isPro: Bool) -> CameraTools {
        guard !isPro else { return self }
        var tools = self
        tools.peaking = false
        tools.zebras = false
        tools.falseColor = false
        tools.waveform = false
        tools.vectorscope = false
        tools.histogram = false
        tools.guides = false
        tools.desqueeze = .off
        tools.lut = false
        return tools
    }
}

extension SavedLook {
    static let free = builtIn[0].id

    var proFeature: ProFeature? {
        if id == Self.free { return nil }
        return Self.builtIn.contains { $0.id == id } ? .looks : .savedLooks
    }
}
