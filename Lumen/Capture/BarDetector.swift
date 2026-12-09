import CoreGraphics
import CoreVideo
import os

/// Finds black borders around the picture, such as a 4:3 game inside a 16:9 signal, so they can be cropped away.
final class BarDetector: @unchecked Sendable {
    static let full = CGRect(x: 0, y: 0, width: 1, height: 1)

    private struct State {
        var enabled = true
        var counter = 0
        var content = BarDetector.full
        var candidate: CGRect?
        var streak = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// The part of the frame that holds picture, in 0...1 coordinates. The whole frame while detection is off.
    var content: CGRect {
        state.withLock { $0.enabled ? $0.content : Self.full }
    }

    func setEnabled(_ on: Bool) {
        state.withLock { $0.enabled = on }
    }

    func reset() {
        state.withLock {
            $0.content = Self.full
            $0.candidate = nil
            $0.streak = 0
        }
    }

    /// Called for every captured frame; examines about four a second.
    func offer(_ buffer: CVPixelBuffer) {
        let run = state.withLock { s -> Bool in
            guard s.enabled else { return false }
            s.counter &+= 1
            return s.counter % 15 == 0
        }
        guard run, let found = Self.detect(in: buffer) else { return }
        state.withLock { s in
            if let c = s.candidate, Self.close(c, found) {
                s.streak += 1
            } else {
                s.candidate = found
                s.streak = 1
            }
            // Showing more of the picture happens quickly. Cropping in waits longer, so a dark scene doesn't zoom the picture.
            let needed = found.contains(s.content) ? 2 : 6
            if s.streak >= needed, !Self.close(found, s.content) {
                s.content = found
            }
        }
    }

    static func close(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 0.01 && abs(a.minY - b.minY) < 0.01 && abs(a.maxX - b.maxX) < 0.01 && abs(a.maxY - b.maxY) < 0.01
    }

    /// The lit area of one frame, or nil if the frame is black or the lit area is implausibly small.
    static func detect(in buffer: CVPixelBuffer) -> CGRect? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let type = CVPixelBufferGetPixelFormatType(buffer)
        let width: Int
        let height: Int
        let lit: (Int, Int) -> Bool

        if CVPixelBufferIsPlanar(buffer) {
            guard CVPixelBufferGetPlaneCount(buffer) >= 2,
                  let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
                  let cBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)
            else { return nil }
            width = CVPixelBufferGetWidthOfPlane(buffer, 0)
            height = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let yRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let cRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            let y = yBase.assumingMemoryBound(to: UInt8.self)
            let c = cBase.assumingMemoryBound(to: UInt8.self)
            let floor: Int = type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 24 : 36
            // Dark saturated colours have little luma, so chroma counts too.
            lit = { px, py in
                if Int(y[py * yRow + px]) > floor { return true }
                let i = (py / 2) * cRow + (px / 2) * 2
                return abs(Int(c[i]) - 128) + abs(Int(c[i + 1]) - 128) > 12
            }
        } else {
            guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
            width = CVPixelBufferGetWidth(buffer)
            height = CVPixelBufferGetHeight(buffer)
            let row = CVPixelBufferGetBytesPerRow(buffer)
            let p = base.assumingMemoryBound(to: UInt8.self)
            lit = { px, py in
                let i = py * row + px * 4
                return max(p[i], p[i + 1], p[i + 2]) > 24
            }
        }
        guard width > 16, height > 16 else { return nil }

        func rowLit(_ py: Int) -> Bool {
            var hits = 0
            for px in stride(from: 0, to: width, by: 8) where lit(px, py) {
                hits += 1
                if hits >= 3 { return true }
            }
            return false
        }
        func columnLit(_ px: Int, from top: Int, to bottom: Int) -> Bool {
            var hits = 0
            for py in stride(from: top, through: bottom, by: 8) where lit(px, py) {
                hits += 1
                if hits >= 3 { return true }
            }
            return false
        }

        var top = 0
        while top < height, !rowLit(top) { top += 2 }
        guard top < height else { return nil }
        var bottom = height - 1
        while bottom > top, !rowLit(bottom) { bottom -= 2 }
        var left = 0
        while left < width, !columnLit(left, from: top, to: bottom) { left += 2 }
        var right = width - 1
        while right > left, !columnLit(right, from: top, to: bottom) { right -= 2 }

        func snap(_ v: CGFloat) -> CGFloat { (v * 200).rounded() / 200 }
        var minX = snap(CGFloat(left) / CGFloat(width))
        var maxX = snap(CGFloat(right + 1) / CGFloat(width))
        var minY = snap(CGFloat(top) / CGFloat(height))
        var maxY = snap(CGFloat(bottom + 1) / CGFloat(height))
        if minX < 0.02 { minX = 0 }
        if minY < 0.02 { minY = 0 }
        if maxX > 0.98 { maxX = 1 }
        if maxY > 0.98 { maxY = 1 }
        guard maxX - minX > 0.3, maxY - minY > 0.3 else { return nil }
        // Real bars sit on two opposite sides and match in width. Anything else is a dark scene, such as a logo on black.
        let pillarbox = minY == 0 && maxY == 1 && abs(minX - (1 - maxX)) < 0.02
        let letterbox = minX == 0 && maxX == 1 && abs(minY - (1 - maxY)) < 0.02
        guard pillarbox || letterbox else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
