import CoreGraphics
import CoreMedia
import CoreVideo
import QuartzCore

/// Synthetic 60 fps source: SMPTE-style bars, a pixel grid and a moving box. Lets the renderer run without a capture card.
final class TestPatternSource {
    static let size = CGSize(width: 640, height: 360)

    private let frames: FrameBox
    private var timer: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var tick = 0

    init(frames: FrameBox) {
        self.frames = frames
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(Self.size.width),
            kCVPixelBufferHeightKey as String: Int(Self.size.height),
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    }

    func start() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "lumen.testpattern", qos: .userInteractive))
        t.schedule(deadline: .now(), repeating: .milliseconds(16))
        t.setEventHandler { [weak self] in self?.render() }
        t.resume()
        timer = t
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// 75% colour bars: white, yellow, cyan, green, magenta, red, blue.
    static let bars: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (0.75, 0.75, 0.75), (0.75, 0.75, 0), (0, 0.75, 0.75), (0, 0.75, 0),
        (0.75, 0, 0.75), (0.75, 0, 0), (0, 0, 0.75),
    ]

    /// Bars with hard, pixel-aligned edges, so no blended colours land between the targets on a vectorscope.
    static func drawBars(in ctx: CGContext, width w: Int, height h: Int) {
        ctx.setShouldAntialias(false)
        defer { ctx.setShouldAntialias(true) }
        for (i, c) in bars.enumerated() {
            let x0 = i * w / bars.count, x1 = (i + 1) * w / bars.count
            ctx.setFillColor(red: c.r, green: c.g, blue: c.b, alpha: 1)
            ctx.fill(CGRect(x: x0, y: Int(CGFloat(h) * 0.35), width: x1 - x0, height: h - Int(CGFloat(h) * 0.35)))
        }
    }

    private func render() {
        guard let pool else { return }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        guard let buffer = out else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }

        Self.drawBars(in: ctx, width: w, height: h)

        let rampH = CGFloat(h) * 0.15
        for x in 0..<w {
            let v = CGFloat(x) / CGFloat(w - 1)
            ctx.setFillColor(red: v, green: v, blue: v, alpha: 1)
            ctx.fill(CGRect(x: CGFloat(x), y: CGFloat(h) * 0.2, width: 1, height: rampH))
        }

        ctx.setFillColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: Int(CGFloat(h) * 0.2)))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        for x in stride(from: 0, to: w, by: 2) {
            ctx.fill(CGRect(x: x, y: 0, width: 1, height: 12))
        }

        let boxX = (sin(Double(tick) / 40) * 0.5 + 0.5) * Double(w - 40)
        ctx.setFillColor(red: 1, green: 0.4, blue: 0.1, alpha: 1)
        ctx.fill(CGRect(x: Double(Int(boxX)), y: Double(h) * 0.05 + 14, width: 40, height: 40))

        tick += 1
        frames.put(buffer, time: CMClockGetTime(CMClockGetHostTimeClock()))
    }
}
