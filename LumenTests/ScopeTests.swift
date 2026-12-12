import CoreGraphics
import Metal
import XCTest
@testable import Lumen

final class ScopeMathTests: XCTestCase {
    func testGreyHasNoChromaAndSitsAtTheCentre() {
        let c = ScopeMath.chroma(r: 0.5, g: 0.5, b: 0.5)
        XCTAssertEqual(c.cb, 0, accuracy: 1e-6)
        XCTAssertEqual(c.cr, 0, accuracy: 1e-6)
        let cell = ScopeMath.vectorCell(cb: c.cb, cr: c.cr)
        XCTAssertEqual(cell.x, 128)
        XCTAssertEqual(cell.y, 127)
    }

    func testFullSaturationPrimariesReachHalfScale() {
        let blue = ScopeMath.chroma(r: 0, g: 0, b: 1)
        XCTAssertEqual(blue.cb, 0.5, accuracy: 1e-5)
        let red = ScopeMath.chroma(r: 1, g: 0, b: 0)
        XCTAssertEqual(red.cr, 0.5, accuracy: 1e-5)
    }

    func testRec709ColourBarPositions() {
        func point(_ name: String) -> (cb: Float, cr: Float, degrees: Float) {
            let bar = ScopeMath.bars75.first { $0.name == name }!
            let c = ScopeMath.chroma(r: bar.r, g: bar.g, b: bar.b)
            var deg = atan2(c.cr, c.cb) * 180 / .pi
            if deg < 0 { deg += 360 }
            return (c.cb, c.cr, deg)
        }
        // 75% red: Cb -0.0859, Cr 0.375, the textbook 103 degrees.
        XCTAssertEqual(point("R").cb, -0.0859, accuracy: 1e-3)
        XCTAssertEqual(point("R").cr, 0.375, accuracy: 1e-3)
        XCTAssertEqual(point("R").degrees, 103.4, accuracy: 0.5)
        // Complementary bars sit opposite each other through the centre.
        for (a, b) in [("R", "CY"), ("G", "MG"), ("B", "YL")] {
            XCTAssertEqual(point(a).cb, -point(b).cb, accuracy: 1e-5, a)
            XCTAssertEqual(point(a).cr, -point(b).cr, accuracy: 1e-5, a)
        }
        XCTAssertEqual(point("B").cb, 0.375, accuracy: 1e-3)
    }

    func testSkinLineSitsBetweenRedAndYellow() {
        func angle(_ r: Float, _ g: Float, _ b: Float) -> Float {
            let c = ScopeMath.chroma(r: r, g: g, b: b)
            var deg = atan2(c.cr, c.cb) * 180 / .pi
            if deg < 0 { deg += 360 }
            return deg
        }
        XCTAssertGreaterThan(ScopeMath.skinAngle, angle(0.75, 0, 0))
        XCTAssertLessThan(ScopeMath.skinAngle, angle(0.75, 0.75, 0))
        // A mid skin tone lands close to the line.
        XCTAssertEqual(angle(0.85, 0.62, 0.5), ScopeMath.skinAngle, accuracy: 6)
    }

    func testVideoRangeLevelsRescaleToTheFullSpan() {
        XCTAssertEqual(ScopeMath.level(code: 16, videoRange: true), 0, accuracy: 1e-6)
        XCTAssertEqual(ScopeMath.level(code: 235, videoRange: true), 1, accuracy: 1e-6)
        XCTAssertEqual(ScopeMath.level(code: 16, videoRange: false), 16.0 / 255, accuracy: 1e-6)
        XCTAssertEqual(ScopeMath.level(code: 255, videoRange: false), 1, accuracy: 1e-6)
    }

    func testClippingEndsAreTheExtremeBins() {
        XCTAssertEqual(ScopeMath.histogramBin(level: -0.2), 0)
        XCTAssertEqual(ScopeMath.histogramBin(level: 1.3), 255)
        XCTAssertTrue(ScopeMath.isClippedLow(0))
        XCTAssertFalse(ScopeMath.isClippedLow(1.0 / 255))
        XCTAssertTrue(ScopeMath.isClippedHigh(1))
        XCTAssertFalse(ScopeMath.isClippedHigh(254.0 / 255))
    }
}

final class ScopeLayoutTests: XCTestCase {
    private let sizes: [(String, CGSize)] = [
        ("iPad landscape", CGSize(width: 1376, height: 1032)), ("iPad portrait", CGSize(width: 1032, height: 1376)),
        ("iPad mini", CGSize(width: 744, height: 1133)), ("Mac small", CGSize(width: 480, height: 300)),
        ("Mac default", CGSize(width: 960, height: 540)), ("Mac full", CGSize(width: 2056, height: 1329)),
    ]
    private let combos: [[Scope]] = [[.waveform], [.vectorscope], [.histogram], [.waveform, .vectorscope], [.vectorscope, .histogram], Scope.allCases]

    func testPanelsStayInsideTheClearAreaAndNeverOverlap() {
        for insets in [ScopeInsets(), ScopeInsets(barGrowth: 40, accessibilitySize: true)] {
            for (name, size) in sizes {
                for scopes in combos {
                    let panels = ScopeLayout.panels(scopes, in: size, insets: insets)
                    let rects = Array(panels.values)
                    for r in rects {
                        XCTAssertGreaterThanOrEqual(r.minX, ScopeLayout.margin, name)
                        XCTAssertLessThanOrEqual(r.maxX, size.width - ScopeLayout.margin + 0.5, name)
                        XCTAssertGreaterThanOrEqual(r.minY, insets.top - 0.5, name)
                        XCTAssertLessThanOrEqual(r.maxY, size.height - insets.bottom + 0.5, name)
                    }
                    for i in rects.indices {
                        for j in rects.indices where j > i {
                            XCTAssertFalse(rects[i].intersects(rects[j]), "\(name) \(scopes)")
                        }
                    }
                }
            }
        }
    }

    func testRoomyScreensShowEveryScopeOnOneRow() {
        let panels = ScopeLayout.panels(Scope.allCases, in: CGSize(width: 1376, height: 1032), insets: ScopeInsets())
        XCTAssertEqual(Set(panels.keys), Set(Scope.allCases))
        XCTAssertEqual(Set(panels.values.map(\.maxY)).count, 1)
        XCTAssertEqual(panels[.vectorscope]?.width, panels[.vectorscope]?.height)
        XCTAssertEqual(panels[.waveform]?.minX, ScopeLayout.margin)
    }

    func testSingleScopeKeepsTheOriginalBottomLeftSpot() {
        let size = CGSize(width: 1376, height: 1032)
        let panel = ScopeLayout.panels([.waveform], in: size, insets: ScopeInsets())[.waveform]!
        XCTAssertEqual(panel.maxY, size.height - ScopeInsets().bottom)
        XCTAssertLessThan(panel.maxX, size.width / 2)
    }

    func testBiggerTextPushesTheScopesClearOfTheBars() {
        let size = CGSize(width: 1032, height: 1376)
        let normal = ScopeLayout.panels([.vectorscope], in: size, insets: ScopeInsets())[.vectorscope]!
        let large = ScopeLayout.panels([.vectorscope], in: size, insets: ScopeInsets(barGrowth: 40, accessibilitySize: true))[.vectorscope]!
        XCTAssertLessThan(large.maxY, normal.maxY)
    }

    func testWhenNothingFitsScopesAreDroppedNotOverlapped() {
        let panels = ScopeLayout.panels(Scope.allCases, in: CGSize(width: 480, height: 280), insets: ScopeInsets())
        XCTAssertLessThan(panels.count, 3)
    }
}

/// Runs the real scope kernels on a synthetic frame and reads the counts back.
final class ScopeGPUTests: XCTestCase {
    private var device: MTLDevice!
    private var queue: MTLCommandQueue!
    private var scopes: ScopeRenderer!

    override func setUpWithError() throws {
        device = try XCTUnwrap(MTLCreateSystemDefaultDevice(), "no Metal device")
        queue = try XCTUnwrap(device.makeCommandQueue())
        let library = try XCTUnwrap(device.makeDefaultLibrary())
        scopes = try XCTUnwrap(ScopeRenderer(device: device, library: library, pixelFormat: .rgba16Float))
    }

    private func bgraTexture(width: Int = 64, height: Int = 36, _ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> MTLTexture {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let o = (y * width + x) * 4
                (bytes[o], bytes[o + 1], bytes[o + 2]) = (b, g, r)
            }
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        let t = device.makeTexture(descriptor: d)!
        t.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
        return t
    }

    private func yuvTextures(y: UInt8, cb: UInt8, cr: UInt8, width: Int = 64, height: Int = 36) -> (MTLTexture, MTLTexture) {
        let ld = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false)
        let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: width / 2, height: height / 2, mipmapped: false)
        let luma = device.makeTexture(descriptor: ld)!
        let chroma = device.makeTexture(descriptor: cd)!
        luma.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                     withBytes: [UInt8](repeating: y, count: width * height), bytesPerRow: width)
        chroma.replace(region: MTLRegionMake2D(0, 0, width / 2, height / 2), mipmapLevel: 0,
                       withBytes: [UInt8](repeating: 0, count: 0) + (0..<(width / 2 * height / 2)).flatMap { _ in [cb, cr] }, bytesPerRow: width)
        return (luma, chroma)
    }

    private func run(_ source: MTLTexture, chroma: MTLTexture? = nil, yuv: Float = 0) {
        let commands = queue.makeCommandBuffer()!
        scopes.accumulate(source: source, chroma: chroma, yuv: yuv, generation: UInt64.random(in: 0..<1_000_000),
                          vectorscope: true, histogram: true, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertEqual(commands.status, .completed)
    }

    private func vector() -> [UInt32] {
        let n = ScopeMath.vectorSize * ScopeMath.vectorSize
        return Array(UnsafeBufferPointer(start: scopes.vectorBins.contents().assumingMemoryBound(to: UInt32.self), count: n))
    }

    private func histogram() -> [UInt32] {
        Array(UnsafeBufferPointer(start: scopes.histogramBins.contents().assumingMemoryBound(to: UInt32.self), count: 4 * 256 + 8))
    }

    private let total = UInt32(ScopeRenderer.samplesX * ScopeRenderer.samplesY)

    func testSolidGreyIsOneHistogramSpikeInEveryChannel() {
        run(bgraTexture { _, _ in (128, 128, 128) })
        let h = histogram()
        for channel in 0..<4 {
            let bins = Array(h[channel * 256..<(channel + 1) * 256])
            XCTAssertEqual(bins[128], total, "channel \(channel)")
            XCTAssertEqual(bins.reduce(0, +), total, "channel \(channel)")
        }
        XCTAssertEqual(h[1024], total)
    }

    func testSolidGreyIsOneVectorscopeCellAtTheCentre() {
        run(bgraTexture { _, _ in (128, 128, 128) })
        let v = vector()
        let cell = ScopeMath.vectorCell(cb: 0, cr: 0)
        XCTAssertEqual(v[cell.y * ScopeMath.vectorSize + cell.x], total)
        XCTAssertEqual(v.reduce(0, +), total)
    }

    func testFullRangeBlackAndWhiteClipAtTheEnds() {
        run(bgraTexture { x, _ in x < 32 ? (0, 0, 0) : (255, 255, 255) })
        let h = histogram()
        XCTAssertEqual(h[0], total / 2)
        XCTAssertEqual(h[255], total / 2)
        XCTAssertEqual(h[256], total / 2, "red low clip")
        XCTAssertEqual(h[3 * 256 + 255], total / 2, "blue high clip")
    }

    func testVideoRangeLumaIsRescaledToTheFullSpan() {
        // Y 16 and 235 are 0% and 100% in video range.
        let (blackY, blackC) = yuvTextures(y: 16, cb: 128, cr: 128)
        run(blackY, chroma: blackC, yuv: 2)
        XCTAssertEqual(histogram()[0], total)
        let (whiteY, whiteC) = yuvTextures(y: 235, cb: 128, cr: 128)
        run(whiteY, chroma: whiteC, yuv: 2)
        XCTAssertEqual(histogram()[255], total)
        // The same codes in full range are near-black and near-white, not clipped.
        run(blackY, chroma: blackC, yuv: 1)
        XCTAssertEqual(histogram()[ScopeMath.histogramBin(level: 16.0 / 255)], total)
        run(whiteY, chroma: whiteC, yuv: 1)
        XCTAssertEqual(histogram()[ScopeMath.histogramBin(level: 235.0 / 255)], total)
    }

    func testVideoRangeMidGreyLandsOnItsBin() {
        let (y, c) = yuvTextures(y: 126, cb: 128, cr: 128)
        run(y, chroma: c, yuv: 2)
        let bin = ScopeMath.histogramBin(level: ScopeMath.level(code: 126, videoRange: true))
        XCTAssertEqual(histogram()[bin], total)
    }

    func testColourBarsLandOnTheirVectorscopeTargets() {
        let bars = ScopeMath.bars75
        let width = 60
        run(bgraTexture(width: width, height: 36) { x, _ in
            let bar = bars[min(x * bars.count / width, bars.count - 1)]
            return (UInt8((bar.r * 255).rounded()), UInt8((bar.g * 255).rounded()), UInt8((bar.b * 255).rounded()))
        })
        let v = vector()
        XCTAssertEqual(v.reduce(0, +), total)
        var covered: UInt32 = 0
        for bar in bars {
            let c = ScopeMath.chroma(r: bar.r, g: bar.g, b: bar.b)
            let cell = ScopeMath.vectorCell(cb: c.cb, cr: c.cr)
            var near: UInt32 = 0
            for dy in -1...1 { for dx in -1...1 { near += v[(cell.y + dy) * ScopeMath.vectorSize + cell.x + dx] } }
            XCTAssertGreaterThan(near, total / UInt32(bars.count) * 9 / 10, bar.name)
            covered += near
        }
        XCTAssertEqual(covered, total)
    }

    func testYUVChromaMatchesTheDecodedColour() {
        // Full-range Rec.709 red: Y 54, Cb 99, Cr 255.
        let (y, c) = yuvTextures(y: 54, cb: 99, cr: 255)
        run(y, chroma: c, yuv: 1)
        let cell = ScopeMath.vectorCell(cb: -0.1146, cr: 0.5)
        let v = vector()
        var near: UInt32 = 0
        for dy in -1...1 { for dx in -1...1 { near += v[max(0, cell.y + dy) * ScopeMath.vectorSize + cell.x + dx] } }
        XCTAssertEqual(near, total)
    }

    func testHistogramScaleIgnoresTheClippedEndsAndTracksTheTallestBin() {
        run(bgraTexture { x, _ in x < 16 ? (0, 0, 0) : (100, 100, 100) })
        XCTAssertEqual(histogram()[1024], total * 3 / 4)
    }

    func testScopesCountEveryFrameOnceEvenWhenToggledTogether() {
        let t = bgraTexture { _, _ in (60, 60, 60) }
        let commands = queue.makeCommandBuffer()!
        scopes.accumulate(source: t, chroma: nil, yuv: 0, generation: 7, vectorscope: true, histogram: true, commands: commands)
        scopes.accumulate(source: t, chroma: nil, yuv: 0, generation: 7, vectorscope: true, histogram: true, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        XCTAssertEqual(vector().reduce(0, +), total)
    }

    func testTestPatternBarsAreTheVectorscopeTargets() throws {
        let w = 640, h = 360
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
            TestPatternSource.drawBars(in: ctx, width: w, height: h)
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        let texture = device.makeTexture(descriptor: d)!
        texture.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        // Keep only the bar rows in view: the top of the image is the bars (CGContext rows run bottom-up).
        let barRows = 0..<Int(Float(h) * 0.65)
        var seen = Set<[UInt8]>()
        for y in barRows { for x in 0..<w { let o = (y * w + x) * 4; seen.insert(Array(bytes[o..<o + 3])) } }
        XCTAssertEqual(seen.count, TestPatternSource.bars.count, "bars have hard edges, no blended colours")

        run(texture)
        let v = vector()
        let bandCells = Float(barRows.count) / Float(h)
        let counted = v.reduce(0, +)
        XCTAssertEqual(counted, total)
        let perBar = Float(total) * bandCells / Float(TestPatternSource.bars.count)
        for (i, bar) in TestPatternSource.bars.enumerated() {
            let c = ScopeMath.chroma(r: Float(bar.r), g: Float(bar.g), b: Float(bar.b))
            if i > 0 {
                let target = ScopeMath.bars75[i - 1]
                let t = ScopeMath.chroma(r: target.r, g: target.g, b: target.b)
                XCTAssertEqual(c.cb, t.cb, accuracy: 1e-6, target.name)
                XCTAssertEqual(c.cr, t.cr, accuracy: 1e-6, target.name)
            }
            func code(_ x: CGFloat) -> Float { Float((x * 255).rounded()) / 255 }
            let stored = ScopeMath.chroma(r: code(bar.r), g: code(bar.g), b: code(bar.b))
            let cell = ScopeMath.vectorCell(cb: stored.cb, cr: stored.cr)
            XCTAssertGreaterThan(Float(v[cell.y * ScopeMath.vectorSize + cell.x]), perBar * 0.9, "bar \(i)")
        }
    }
}
