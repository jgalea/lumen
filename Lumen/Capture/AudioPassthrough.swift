import AVFoundation
import Observation
import os

/// Routes the capture card's USB audio input straight to the speakers, with an optional delay to match the picture.
/// A tap on the input feeds the level meter and, while recording, the recorder.
@Observable
@MainActor
final class AudioPassthrough {
    typealias Sink = @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void

    private(set) var isRunning = false
    /// Format of the card's audio while passthrough runs; the recorder matches it.
    private(set) var inputFormat: AVAudioFormat?
    /// Peak level of the input, 0...1, updated about ten times a second.
    private(set) var level: Float = 0

    var volume: Float = 1 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    /// Milliseconds.
    var delay: Float = 0 {
        didSet { applyDelay() }
    }

    /// Keeps a playback session active while Picture in Picture is up, even with passthrough off, because PiP needs one.
    /// It mixes with other apps, so music from elsewhere keeps playing while Lumen is muted.
    var holdsSession = false {
        didSet {
            guard holdsSession != oldValue, !isRunning else { return }
            applyHeldSession()
        }
    }

    private func applyHeldSession() {
        let session = AVAudioSession.sharedInstance()
        if holdsSession {
            try? session.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
            try? session.setActive(true)
        } else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let delayNode = AVAudioUnitDelay()
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    @ObservationIgnored private var restarting = false
    @ObservationIgnored private let sink = OSAllocatedUnfairLock<Sink?>(initialState: nil)

    init() {
        engine.attach(delayNode)
        delayNode.feedback = 0
        delayNode.wetDryMix = 100
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            Task { @MainActor in self?.routeChanged(reason) }
        }
    }

    /// Starting the engine changes the route itself, so only a new or removed device, or a new input format, restarts it.
    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        guard isRunning, !restarting else { return }
        if reason != .newDeviceAvailable && reason != .oldDeviceUnavailable {
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard let current = inputFormat,
                  format.sampleRate != current.sampleRate || format.channelCount != current.channelCount
            else { return }
        }
        restarting = true
        Task {
            stop(deactivating: false)
            await start()
            restarting = false
        }
    }

    func setSink(_ newSink: Sink?) {
        sink.withLock { $0 = newSink }
    }

    func start() async {
        guard !isRunning else { return }
        guard await AVAudioApplication.requestRecordPermission() else { return }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try session.setPreferredIOBufferDuration(0.005)
            try session.setActive(true)
        } catch {
            return
        }
        guard let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) else { return }
        try? session.setPreferredInput(usb)

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { return }
        engine.connect(input, to: delayNode, format: format)
        engine.connect(delayNode, to: engine.mainMixerNode, format: format)
        delayNode.lowPassCutoff = Float(format.sampleRate / 2)
        applyDelay()
        engine.mainMixerNode.outputVolume = volume
        installTap(on: input, format: format)
        do {
            try engine.start()
            isRunning = true
            inputFormat = format
        } catch {
            input.removeTap(onBus: 0)
            engine.disconnectNodeOutput(input)
            engine.disconnectNodeOutput(delayNode)
        }
    }

    func stop() {
        stop(deactivating: true)
    }

    private func stop(deactivating: Bool) {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.disconnectNodeOutput(engine.inputNode)
        engine.disconnectNodeOutput(delayNode)
        isRunning = false
        inputFormat = nil
        level = 0
        if deactivating { applyHeldSession() }
    }

    private func applyDelay() {
        delayNode.delayTime = TimeInterval(max(0, delay)) / 1000
        delayNode.bypass = delay < 1
    }

    private func installTap(on input: AVAudioInputNode, format: AVAudioFormat) {
        let sink = self.sink
        let meter = OSAllocatedUnfairLock(initialState: (peak: Float(0), last: CFAbsoluteTime(0)))
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, time in
            sink.withLock { $0 }?(buffer, time)

            var peak: Float = 0
            if let channels = buffer.floatChannelData {
                for ch in 0..<Int(buffer.format.channelCount) {
                    for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channels[ch][i])) }
                }
            }
            let now = CFAbsoluteTimeGetCurrent()
            let publish: Float? = meter.withLock { m in
                m.peak = max(m.peak, peak)
                guard now - m.last > 0.1 else { return nil }
                defer { m.peak = 0; m.last = now }
                return m.peak
            }
            if let publish {
                Task { @MainActor in self?.level = min(1, publish) }
            }
        }
    }
}
