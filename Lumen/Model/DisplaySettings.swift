import CoreGraphics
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

struct LCDEffect: Codable, Equatable {
    var enabled = false
    var grid: Float = 0.5

    static let defaults = LCDEffect()
}

enum AspectMode: String, CaseIterable, Codable, Identifiable {
    case source, r4x3, r16x9, r16x10, r3x2

    var id: String { rawValue }

    var label: String {
        switch self {
        case .source: "Source"
        case .r4x3: "4:3"
        case .r16x9: "16:9"
        case .r16x10: "16:10"
        case .r3x2: "3:2"
        }
    }

    /// Width over height, or nil to keep the source's own shape.
    var ratio: CGFloat? {
        switch self {
        case .source: nil
        case .r4x3: 4.0 / 3.0
        case .r16x9: 16.0 / 9.0
        case .r16x10: 16.0 / 10.0
        case .r3x2: 3.0 / 2.0
        }
    }
}

/// Everything that shapes the picture. Saved looks store exactly this.
struct Look: Codable, Equatable {
    var scaleMode: ScaleMode = .fit
    var aspect: AspectMode = .source
    /// Fraction trimmed from each edge to hide overscan junk.
    var crop: Float = 0
    /// Crops black bars the source sends around a smaller picture.
    var autoCrop = true
    var sharpPixels = false
    var upscale = false
    var picture = PictureAdjustment.neutral
    var retro = RetroEffect.defaults
    var lcd = LCDEffect.defaults

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Look()
        scaleMode = (try? c.decodeIfPresent(ScaleMode.self, forKey: .scaleMode)) ?? d.scaleMode
        aspect = (try? c.decodeIfPresent(AspectMode.self, forKey: .aspect)) ?? d.aspect
        crop = (try? c.decodeIfPresent(Float.self, forKey: .crop)) ?? d.crop
        autoCrop = (try? c.decodeIfPresent(Bool.self, forKey: .autoCrop)) ?? d.autoCrop
        sharpPixels = (try? c.decodeIfPresent(Bool.self, forKey: .sharpPixels)) ?? d.sharpPixels
        upscale = (try? c.decodeIfPresent(Bool.self, forKey: .upscale)) ?? d.upscale
        picture = (try? c.decodeIfPresent(PictureAdjustment.self, forKey: .picture)) ?? d.picture
        retro = (try? c.decodeIfPresent(RetroEffect.self, forKey: .retro)) ?? d.retro
        lcd = (try? c.decodeIfPresent(LCDEffect.self, forKey: .lcd)) ?? d.lcd
    }
}

struct SavedLook: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var look: Look

    static let builtIn: [SavedLook] = {
        var retroTV = Look()
        retroTV.aspect = .r4x3
        retroTV.retro.enabled = true

        var handheld = Look()
        handheld.scaleMode = .integer
        handheld.sharpPixels = true
        handheld.lcd.enabled = true

        var vivid = Look()
        vivid.upscale = true
        vivid.picture.contrast = 1.1
        vivid.picture.saturation = 1.25

        func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }
        return [
            SavedLook(id: id(1), name: "Clean", look: Look()),
            SavedLook(id: id(2), name: "Retro TV", look: retroTV),
            SavedLook(id: id(3), name: "Handheld LCD", look: handheld),
            SavedLook(id: id(4), name: "Vivid", look: vivid),
        ]
    }()
}

@Observable
final class DisplaySettings {
    struct Stored: Codable {
        var look = Look()
        var luminance: Float = 1
        var flipHorizontal = false
        var flipVertical = false
        var audioEnabled = true
        var volume: Float = 1
        var audioDelay: Float = 0
        var keepControlsVisible = false
        var showStats = false
        var gameMode = false
        var savedLooks: [SavedLook] = []

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let d = Stored()
            if let look = try? c.decodeIfPresent(Look.self, forKey: .look) {
                self.look = look
            } else {
                // The first release kept the look fields at the top level.
                look = (try? Look(from: decoder)) ?? d.look
            }
            luminance = (try? c.decodeIfPresent(Float.self, forKey: .luminance)) ?? d.luminance
            flipHorizontal = (try? c.decodeIfPresent(Bool.self, forKey: .flipHorizontal)) ?? d.flipHorizontal
            flipVertical = (try? c.decodeIfPresent(Bool.self, forKey: .flipVertical)) ?? d.flipVertical
            audioEnabled = (try? c.decodeIfPresent(Bool.self, forKey: .audioEnabled)) ?? d.audioEnabled
            volume = (try? c.decodeIfPresent(Float.self, forKey: .volume)) ?? d.volume
            audioDelay = (try? c.decodeIfPresent(Float.self, forKey: .audioDelay)) ?? d.audioDelay
            keepControlsVisible = (try? c.decodeIfPresent(Bool.self, forKey: .keepControlsVisible)) ?? d.keepControlsVisible
            showStats = (try? c.decodeIfPresent(Bool.self, forKey: .showStats)) ?? d.showStats
            gameMode = (try? c.decodeIfPresent(Bool.self, forKey: .gameMode)) ?? d.gameMode
            savedLooks = (try? c.decodeIfPresent([SavedLook].self, forKey: .savedLooks)) ?? d.savedLooks
        }
    }

    var look: Look { didSet { save() } }
    /// Below 1 dims past the system minimum; above 1 pushes into the EDR range when the screen has headroom.
    var luminance: Float { didSet { save() } }
    var flipHorizontal: Bool { didSet { save() } }
    var flipVertical: Bool { didSet { save() } }
    var audioEnabled: Bool { didSet { save() } }
    var volume: Float { didSet { save() } }
    /// Milliseconds the speaker output waits, to line the sound up with the picture.
    var audioDelay: Float { didSet { save() } }
    var keepControlsVisible: Bool { didSet { save() } }
    var showStats: Bool { didSet { save() } }
    /// Skips upscaling and the audio delay and prefers the quickest capture format, keeping the saved values.
    var gameMode: Bool { didSet { save() } }
    var savedLooks: [SavedLook] { didSet { save() } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored static let key = "displaySettings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let s = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
        look = s.look
        luminance = s.luminance
        flipHorizontal = s.flipHorizontal
        flipVertical = s.flipVertical
        audioEnabled = s.audioEnabled
        volume = s.volume
        audioDelay = s.audioDelay
        keepControlsVisible = s.keepControlsVisible
        showStats = s.showStats
        gameMode = s.gameMode
        savedLooks = s.savedLooks
    }

    var allLooks: [SavedLook] { SavedLook.builtIn + savedLooks }

    func saveLook(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        savedLooks.append(SavedLook(name: trimmed, look: look))
    }

    func deleteLooks(at offsets: IndexSet) {
        savedLooks.remove(atOffsets: offsets)
    }

    func cycleScaleMode() {
        let all = ScaleMode.allCases
        let i = all.firstIndex(of: look.scaleMode) ?? 0
        look.scaleMode = all[(i + 1) % all.count]
    }

    private func save() {
        var s = Stored()
        s.look = look
        s.luminance = luminance
        s.flipHorizontal = flipHorizontal
        s.flipVertical = flipVertical
        s.audioEnabled = audioEnabled
        s.volume = volume
        s.audioDelay = audioDelay
        s.keepControlsVisible = keepControlsVisible
        s.showStats = showStats
        s.gameMode = gameMode
        s.savedLooks = savedLooks
        if let data = try? JSONEncoder().encode(s) { defaults.set(data, forKey: Self.key) }
    }
}
