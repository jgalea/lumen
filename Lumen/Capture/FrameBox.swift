import QuartzCore
import CoreMedia
import CoreVideo
import os

/// Latest frame handed from the capture queue to the render loop. Older frames are dropped, never queued.
/// Also feeds every frame to an optional sink (the recorder) and keeps the counters the stats overlay shows.
final class FrameBox: @unchecked Sendable {
    typealias Sink = @Sendable (CVPixelBuffer, CMTime) -> Void

    let bars = BarDetector()
    let signal = SignalMonitor()

    struct Counters: Equatable {
        var delivered: UInt64 = 0
        var dropped: UInt64 = 0
    }

    private struct State {
        var buffer: CVPixelBuffer?
        var time: CMTime = .invalid
        /// Host time the frame reached the app, to split the delay between the card and Lumen.
        var arrival: CFTimeInterval = 0
        var generation: UInt64 = 0
        var counters = Counters()
        var observers: [ObjectIdentifier: @Sendable () -> Void] = [:]
        var sink: Sink?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// `time` is on the host clock, so it lines up with audio timestamps and CACurrentMediaTime.
    func put(_ buffer: CVPixelBuffer, time: CMTime) {
        let (sink, observers) = state.withLock {
            $0.buffer = buffer
            $0.time = time
            $0.arrival = CACurrentMediaTime()
            $0.generation &+= 1
            $0.counters.delivered &+= 1
            return ($0.sink, Array($0.observers.values))
        }
        sink?(buffer, time)
        for observer in observers { observer() }
    }

    /// Called after every new frame, so each screen can draw it straight away. One observer per owner; nil removes it.
    func setObserver(_ observer: (@Sendable () -> Void)?, for owner: AnyObject) {
        state.withLock { $0.observers[ObjectIdentifier(owner)] = observer }
    }

    func noteDropped() {
        state.withLock { $0.counters.dropped &+= 1 }
    }

    func clear() {
        state.withLock {
            $0.buffer = nil
            $0.time = .invalid
            $0.generation &+= 1
        }
    }

    func setSink(_ sink: Sink?) {
        state.withLock { $0.sink = sink }
    }

    func latest() -> (buffer: CVPixelBuffer?, generation: UInt64, time: CMTime, arrival: CFTimeInterval) {
        state.withLock { ($0.buffer, $0.generation, $0.time, $0.arrival) }
    }

    var counters: Counters {
        state.withLock { $0.counters }
    }
}
