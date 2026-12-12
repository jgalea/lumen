import CoreVideo
import QuartzCore
import os

/// Tells whether the card is delivering a usable picture: frames arriving, and not nothing but black or one flat colour.
final class SignalMonitor: @unchecked Sendable {
    static let silenceLimit: CFTimeInterval = 1.5
    static let blackLimit: CFTimeInterval = 5

    private struct State {
        var since: CFTimeInterval = CACurrentMediaTime()
        var lastFrame: CFTimeInterval?
        var lastLit: CFTimeInterval?
        var counter = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func reset() {
        state.withLock { $0 = State() }
    }

    /// Called for every captured frame; looks at the pixels of about ten a second.
    func offer(_ buffer: CVPixelBuffer, at now: CFTimeInterval = CACurrentMediaTime()) {
        let check = state.withLock { s -> Bool in
            s.lastFrame = now
            s.counter &+= 1
            return s.counter % 6 == 1
        }
        guard check, !Self.isBlack(buffer), !Self.isFlat(buffer) else { return }
        state.withLock { $0.lastLit = now }
    }

    func noPicture(at now: CFTimeInterval = CACurrentMediaTime()) -> Bool {
        state.withLock { s in
            Self.evaluate(since: s.since, lastFrame: s.lastFrame, lastLit: s.lastLit, now: now)
        }
    }

    static func evaluate(since: CFTimeInterval, lastFrame: CFTimeInterval?, lastLit: CFTimeInterval?, now: CFTimeInterval) -> Bool {
        if now - (lastFrame ?? since) > silenceLimit { return true }
        return now - (lastLit ?? since) > blackLimit
    }

    /// True when every pixel of a dense sample is black, give or take noise. Dark scenes and fades still count as a picture.
    static func isBlack(_ buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let step = 4
        let type = CVPixelBufferGetPixelFormatType(buffer)
        if CVPixelBufferIsPlanar(buffer) {
            guard CVPixelBufferGetPlaneCount(buffer) >= 2,
                  let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
                  let cBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)
            else { return false }
            let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let yRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let cRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            let y = yBase.assumingMemoryBound(to: UInt8.self)
            let c = cBase.assumingMemoryBound(to: UInt8.self)
            let ceiling: UInt8 = type == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ? 4 : 18
            for py in stride(from: 0, to: height, by: step) {
                for px in stride(from: 0, to: width, by: step) {
                    if y[py * yRow + px] > ceiling { return false }
                    let i = (py / 2) * cRow + (px / 2) * 2
                    if abs(Int(c[i]) - 128) > 4 || abs(Int(c[i + 1]) - 128) > 4 { return false }
                }
            }
            return true
        }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let p = base.assumingMemoryBound(to: UInt8.self)
        for py in stride(from: 0, to: height, by: step) {
            for px in stride(from: 0, to: width, by: step) {
                let i = py * row + px * 4
                if max(p[i], p[i + 1], p[i + 2]) > 6 { return false }
            }
        }
        return true
    }

    static let flatTolerance = 3

    /// True when every pixel of a dense sample is within a couple of levels of the first one, on every channel. Cards send a flat colour when the source has no output.
    static func isFlat(_ buffer: CVPixelBuffer) -> Bool {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }

        let step = 4
        let tol = flatTolerance
        if CVPixelBufferIsPlanar(buffer) {
            guard CVPixelBufferGetPlaneCount(buffer) >= 2,
                  let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
                  let cBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)
            else { return false }
            let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
            let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
            let yRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let cRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
            let y = yBase.assumingMemoryBound(to: UInt8.self)
            let c = cBase.assumingMemoryBound(to: UInt8.self)
            let y0 = Int(y[0]), cb0 = Int(c[0]), cr0 = Int(c[1])
            for py in stride(from: 0, to: height, by: step) {
                for px in stride(from: 0, to: width, by: step) {
                    if abs(Int(y[py * yRow + px]) - y0) > tol { return false }
                    let i = (py / 2) * cRow + (px / 2) * 2
                    if abs(Int(c[i]) - cb0) > tol || abs(Int(c[i + 1]) - cr0) > tol { return false }
                }
            }
            return true
        }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let p = base.assumingMemoryBound(to: UInt8.self)
        let b0 = Int(p[0]), g0 = Int(p[1]), r0 = Int(p[2])
        for py in stride(from: 0, to: height, by: step) {
            for px in stride(from: 0, to: width, by: step) {
                let i = py * row + px * 4
                if abs(Int(p[i]) - b0) > tol || abs(Int(p[i + 1]) - g0) > tol || abs(Int(p[i + 2]) - r0) > tol { return false }
            }
        }
        return true
    }
}
