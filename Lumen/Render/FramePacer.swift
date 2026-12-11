import Foundation

/// Spots a frame stuck in the queue between Lumen and the screen and skips one frame to clear it.
///
/// The card and the screen tick at slightly different rates, so now and then two frames land within one refresh.
/// The second then waits behind the first, and from there every frame waits for a free drawable and reaches the
/// screen a refresh later than it could. That state lasts until a frame is dropped, so Lumen drops one on purpose.
struct FramePacer {
    /// Waits in a row before one frame is skipped.
    static let lateRun = 4
    /// The most waits in a row needed once skips stop helping, for example while the GPU is the bottleneck.
    static let maxLateRun = 512
    /// A wait for a drawable longer than this means the previous frame hasn't reached the screen yet.
    static let threshold: TimeInterval = 0.003

    /// Drawables for the picture's layer. In a window a third one only queues another frame in front of the screen.
    /// Full screen on a display faster than 60 Hz, the picture goes straight to the display, which holds each frame
    /// for longer; with two, nearly every frame then waits and the pacer keeps skipping frames, so the picture stutters.
    static func drawableCount(fullScreen: Bool, refreshRate: Int) -> Int {
        fullScreen && refreshRate > 60 ? 3 : 2
    }

    private var late = 0
    private var needed = lateRun
    private var skipPending = false
    private var clearedSinceSkip = true

    /// Records how long drawing a new frame waited for a free drawable.
    mutating func drew(waited: TimeInterval) {
        guard waited > Self.threshold else {
            late = 0
            clearedSinceSkip = true
            needed = Self.lateRun
            return
        }
        late += 1
        guard late >= needed else { return }
        late = 0
        skipPending = true
        // Still waiting after the last skip: the queue isn't what's slow, so try again less often.
        if !clearedSinceSkip { needed = min(needed * 2, Self.maxLateRun) }
        clearedSinceSkip = false
    }

    /// Whether to skip the next new frame; asking clears the request.
    mutating func takeSkip() -> Bool {
        defer { skipPending = false }
        return skipPending
    }
}
