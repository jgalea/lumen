import CoreVideo
import os

/// Latest frame handed from the capture queue to the render loop. Older frames are dropped, never queued.
final class FrameBox: @unchecked Sendable {
    private struct State {
        var buffer: CVPixelBuffer?
        var generation: UInt64 = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func put(_ buffer: CVPixelBuffer) {
        state.withLock {
            $0.buffer = buffer
            $0.generation &+= 1
        }
    }

    func clear() {
        state.withLock {
            $0.buffer = nil
            $0.generation &+= 1
        }
    }

    func latest() -> (CVPixelBuffer?, UInt64) {
        state.withLock { ($0.buffer, $0.generation) }
    }
}
