import CoreGraphics
import Foundation

enum PeakingColor: String, CaseIterable, Codable, Identifiable {
    case red, green, blue, white, yellow

    var id: String { rawValue }

    var label: String { rawValue.capitalized }

    var rgb: SIMD3<Float> {
        switch self {
        case .red: SIMD3(1, 0.1, 0.1)
        case .green: SIMD3(0.1, 1, 0.2)
        case .blue: SIMD3(0.2, 0.45, 1)
        case .white: SIMD3(1, 1, 1)
        case .yellow: SIMD3(1, 0.9, 0.1)
        }
    }
}

enum FrameLine: String, CaseIterable, Codable, Identifiable {
    case off, r239, r185, r4x3, r1x1, r9x16

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .r239: "2.39:1"
        case .r185: "1.85:1"
        case .r4x3: "4:3"
        case .r1x1: "1:1"
        case .r9x16: "9:16"
        }
    }

    var ratio: CGFloat? {
        switch self {
        case .off: nil
        case .r239: 2.39
        case .r185: 1.85
        case .r4x3: 4.0 / 3.0
        case .r1x1: 1
        case .r9x16: 9.0 / 16.0
        }
    }
}

enum Desqueeze: String, CaseIterable, Codable, Identifiable {
    case off, x133, x150, x180, x200

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .x133: "1.33×"
        case .x150: "1.5×"
        case .x180: "1.8×"
        case .x200: "2×"
        }
    }

    var factor: CGFloat {
        switch self {
        case .off: 1
        case .x133: 1.33
        case .x150: 1.5
        case .x180: 1.8
        case .x200: 2
        }
    }
}

/// Exposure, focus and framing aids for monitoring a camera. Exposure tools read the camera's signal, before the LUT and picture adjustments.
struct CameraTools: Codable, Equatable {
    var peaking = false
    var peakingColor = PeakingColor.red
    var peakingSensitivity: Float = 0.5
    var zebras = false
    /// IRE percentage at and above which zebra stripes show.
    var zebraLevel: Float = 95
    var falseColor = false
    var waveform = false
    var vectorscope = false
    var histogram = false
    var guides = false
    var frameLine = FrameLine.r239
    var centreCross = true
    var thirds = true
    /// 90% action-safe and 80% title-safe boxes.
    var safeAreas = false
    var desqueeze = Desqueeze.off
    var lut = false
    /// File name of the imported LUT inside the app's LUT folder.
    var lutName: String?

    static let defaults = CameraTools()
    static let zebraRange: ClosedRange<Float> = 70...100

    /// Edge strength (a luma Laplacian) above which peaking draws; higher sensitivity marks softer edges.
    var peakingThreshold: Float {
        let s = min(max(peakingSensitivity, 0), 1)
        return 0.2 - 0.17 * s
    }

    /// The same picture without anything drawn over it, for a second screen.
    var cleanFeed: CameraTools {
        var c = self
        c.peaking = false
        c.zebras = false
        c.falseColor = false
        c.waveform = false
        c.vectorscope = false
        c.histogram = false
        c.guides = false
        return c
    }
}

extension CameraTools {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CameraTools()
        peaking = (try? c.decodeIfPresent(Bool.self, forKey: .peaking)) ?? d.peaking
        peakingColor = (try? c.decodeIfPresent(PeakingColor.self, forKey: .peakingColor)) ?? d.peakingColor
        peakingSensitivity = (try? c.decodeIfPresent(Float.self, forKey: .peakingSensitivity)) ?? d.peakingSensitivity
        zebras = (try? c.decodeIfPresent(Bool.self, forKey: .zebras)) ?? d.zebras
        zebraLevel = (try? c.decodeIfPresent(Float.self, forKey: .zebraLevel)) ?? d.zebraLevel
        falseColor = (try? c.decodeIfPresent(Bool.self, forKey: .falseColor)) ?? d.falseColor
        waveform = (try? c.decodeIfPresent(Bool.self, forKey: .waveform)) ?? d.waveform
        vectorscope = (try? c.decodeIfPresent(Bool.self, forKey: .vectorscope)) ?? d.vectorscope
        histogram = (try? c.decodeIfPresent(Bool.self, forKey: .histogram)) ?? d.histogram
        guides = (try? c.decodeIfPresent(Bool.self, forKey: .guides)) ?? d.guides
        frameLine = (try? c.decodeIfPresent(FrameLine.self, forKey: .frameLine)) ?? d.frameLine
        centreCross = (try? c.decodeIfPresent(Bool.self, forKey: .centreCross)) ?? d.centreCross
        thirds = (try? c.decodeIfPresent(Bool.self, forKey: .thirds)) ?? d.thirds
        safeAreas = (try? c.decodeIfPresent(Bool.self, forKey: .safeAreas)) ?? d.safeAreas
        desqueeze = (try? c.decodeIfPresent(Desqueeze.self, forKey: .desqueeze)) ?? d.desqueeze
        lut = (try? c.decodeIfPresent(Bool.self, forKey: .lut)) ?? d.lut
        lutName = (try? c.decodeIfPresent(String.self, forKey: .lutName)) ?? d.lutName
    }
}

/// The false-colour scale, as bands of the camera's luma in IRE percent. Each band runs from the previous band's top to its own.
enum FalseColor {
    struct Band: Equatable {
        let below: Float
        /// nil shows the picture in greyscale.
        let rgb: SIMD3<Float>?
        let name: String
    }

    static let bands: [Band] = [
        //    up to (IRE)        colour                     what it means
        Band(below: 2.5,       rgb: SIMD3(0.50, 0.00, 0.70), name: "Crushed black"),   // purple
        Band(below: 10,        rgb: SIMD3(0.10, 0.30, 1.00), name: "Near black"),      // blue
        Band(below: 40,        rgb: nil,                     name: "Shadows"),
        Band(below: 46,        rgb: SIMD3(0.10, 0.75, 0.20), name: "18% grey"),        // green
        Band(below: 55,        rgb: nil,                     name: "Midtones"),
        Band(below: 60,        rgb: SIMD3(1.00, 0.50, 0.75), name: "Skin"),            // pink
        Band(below: 93,        rgb: nil,                     name: "Highlights"),
        Band(below: 97,        rgb: SIMD3(1.00, 0.90, 0.10), name: "Near clipping"),   // yellow
        Band(below: 99,        rgb: SIMD3(1.00, 0.50, 0.00), name: "Almost clipped"),  // orange
        Band(below: .infinity, rgb: SIMD3(1.00, 0.00, 0.00), name: "Clipped"),         // red
    ]

    static func band(forIRE ire: Float) -> Band {
        bands.first { ire < $0.below } ?? bands[bands.count - 1]
    }

    /// The table as the shader reads it: upper bound as a 0...1 fraction, then the colour, with a negative red for greyscale.
    static var shaderTable: [SIMD4<Float>] {
        bands.map { band in
            let top = band.below.isFinite ? band.below / 100 : 1e6
            guard let c = band.rgb else { return SIMD4(top, -1, 0, 0) }
            return SIMD4(top, c.x, c.y, c.z)
        }
    }
}

/// Signal range the waveform's height covers, and the grid its trace is counted on.
enum WaveformLayout {
    static let range: ClosedRange<Float> = -0.05...1.09
    static let columns = 384
    static let levels = 256

    /// Height of an IRE fraction within the panel, from 0 at the bottom to 1 at the top.
    static func position(of value: Float) -> CGFloat {
        CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
    }
}

extension CameraTools {
    /// The scopes switched on, in the order they sit along the bottom of the picture.
    var activeScopes: [Scope] { Scope.allCases.filter { isOn($0) } }

    func isOn(_ scope: Scope) -> Bool {
        switch scope {
        case .waveform: waveform
        case .vectorscope: vectorscope
        case .histogram: histogram
        }
    }
}
