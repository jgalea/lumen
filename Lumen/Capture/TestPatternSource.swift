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

        let bars: [(CGFloat, CGFloat, CGFloat)] = [(0.75, 0.75, 0.75), (0.75, 0.75, 0), (0, 0.75, 0.75), (0, 0.75, 0),
                                                   (0.75, 0, 0.75), (0.75, 0, 0), (0, 0, 0.75)]
        let barW = CGFloat(w) / CGFloat(bars.count)
        for (i, c) in bars.enumerated() {
            ctx.setFillColor(red: c.0, green: c.1, blue: c.2, alpha: 1)
            ctx.fill(CGRect(x: CGFloat(i) * barW, y: CGFloat(h) * 0.35, width: barW + 1, height: CGFloat(h) * 0.65))
        }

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
        ctx.fill(CGRect(x: boxX, y: Double(h) * 0.05 + 14, width: 40, height: 40))

        tick += 1
        frames.put(buffer, time: CMClockGetTime(CMClockGetHostTimeClock()))
    }
}
