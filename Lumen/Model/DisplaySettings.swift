import Foundation
import Observation

struct PictureAdjustment: Codable, Equatable {
    var brightness: Float = 0
    var contrast: Float = 1
    var saturation: Float = 1
    var hue: Float = 0
    var gamma: Float = 1

    static let neutral = PictureAdjustment()
}

struct RetroEffect: Codable, Equatable {
    var enabled = false
    var curvature: Float = 0.08
    var scanlines: Float = 0.45
    var mask: Float = 0.25
    var vignette: Float = 0.3

    static let defaults = RetroEffect()
}

@Observable
final class DisplaySettings {
    struct Stored: Codable {
        var scaleMode: ScaleMode = .fit
        var sharpPixels = false
        var upscale = false
        var luminance: Float = 1
        var picture = PictureAdjustment.neutral
        var retro = RetroEffect.defaults
        var audioEnabled = true
        var volume: Float = 1
        var keepControlsVisible = false
    }

    var scaleMode: ScaleMode { didSet { save() } }
    var sharpPixels: Bool { didSet { save() } }
    var upscale: Bool { didSet { save() } }
    /// Below 1 dims past the system minimum; above 1 pushes into the EDR range when the screen has headroom.
    var luminance: Float { didSet { save() } }
    var picture: PictureAdjustment { didSet { save() } }
    var retro: RetroEffect { didSet { save() } }
    var audioEnabled: Bool { didSet { save() } }
    var volume: Float { didSet { save() } }
    var keepControlsVisible: Bool { didSet { save() } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private static let key = "displaySettings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let s = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
        scaleMode = s.scaleMode
        sharpPixels = s.sharpPixels
        upscale = s.upscale
        luminance = s.luminance
        picture = s.picture
        retro = s.retro
        audioEnabled = s.audioEnabled
        volume = s.volume
        keepControlsVisible = s.keepControlsVisible
    }

    private func save() {
        let s = Stored(scaleMode: scaleMode, sharpPixels: sharpPixels, upscale: upscale, luminance: luminance,
                       picture: picture, retro: retro, audioEnabled: audioEnabled, volume: volume,
                       keepControlsVisible: keepControlsVisible)
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
    }
}
