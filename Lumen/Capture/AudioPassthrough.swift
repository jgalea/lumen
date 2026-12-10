import AVFoundation
import Observation
import os
#if os(macOS)
import CoreAudio
#endif

/// Routes the capture card's USB audio input straight to the speakers, with an optional delay to match the picture.
/// A tap on the input feeds the level meter and, while recording, the recorder.
/// On the Mac the input is the card's own audio device, found from its video device, and the output is the default one.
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

    #if os(iOS)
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
    #endif

    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private let delayNode = AVAudioUnitDelay()
    @ObservationIgnored private var routeObserver: NSObjectProtocol?
    @ObservationIgnored private var source: CaptureSource?
    @ObservationIgnored private var restarting = false
    /// Bumped by every start and stop, so a start still waiting for permission gives way to a later call.
    @ObservationIgnored private var request = 0
    @ObservationIgnored private let sink = OSAllocatedUnfairLock<Sink?>(initialState: nil)

    init() {
        engine.attach(delayNode)
        delayNode.feedback = 0
        delayNode.wetDryMix = 100
        #if os(iOS)
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            Task { @MainActor in self?.routeChanged(reason) }
        }
        #else
        // The engine stops itself when a device or its format changes, such as the default output switching to headphones.
        routeObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.restart() }
        }
        #endif
    }

    #if os(iOS)
    /// Starting the engine changes the route itself, so only a new or removed device, or a new input format, restarts it.
    private func routeChanged(_ reason: AVAudioSession.RouteChangeReason?) {
        guard isRunning, !restarting else { return }
        if reason != .newDeviceAvailable && reason != .oldDeviceUnavailable {
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard let current = inputFormat,
                  format.sampleRate != current.sampleRate || format.channelCount != current.channelCount
            else { return }
        }
        restart()
    }
    #endif

    private func restart() {
        guard isRunning, !restarting else { return }
        restarting = true
        Task {
            stop(deactivating: false)
            await start(for: source)
            restarting = false
        }
    }

    func setSink(_ newSink: Sink?) {
        sink.withLock { $0 = newSink }
    }

    /// The Mac needs the card's video device to find its audio; the iPad routes whichever USB audio input is plugged in.
    func start(for source: CaptureSource? = nil) async {
        guard !isRunning else { return }
        request += 1
        let ticket = request
        self.source = source
        guard await AVAudioApplication.requestRecordPermission(), ticket == request, !isRunning else { return }

        #if os(iOS)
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
        #else
        // Without the card's own audio device nothing plays: the Mac's microphone would only feed back.
        guard let source, let card = Self.audioDevice(for: source), useInput(card) else { return }
        #endif

        let input = engine.inputNode
        #if os(macOS)
        // After a device switch the node's output still has the old device's format; the device's own format is current.
        let format = input.inputFormat(forBus: 0)
        #else
        let format = input.outputFormat(forBus: 0)
        #endif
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
        request += 1
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.disconnectNodeOutput(engine.inputNode)
        engine.disconnectNodeOutput(delayNode)
        isRunning = false
        inputFormat = nil
        level = 0
        #if os(iOS)
        if deactivating { applyHeldSession() }
        #endif
    }

    private func applyDelay() {
        delayNode.delayTime = TimeInterval(max(0, delay)) / 1000
        delayNode.bypass = delay < 1
    }

    #if os(macOS)
    /// Points the engine's input at one device and keeps its I/O buffer short, for the least delay.
    private func useInput(_ device: AudioDeviceID) -> Bool {
        guard let unit = engine.inputNode.audioUnit else { return false }
        var id = device
        let set = AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                       &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard set == noErr else { return false }
        var frames: UInt32 = 256
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyBufferFrameSize,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &frames)
        return true
    }

    /// The audio input that belongs to the same USB device as the card's video, matched on its USB IDs or its name.
    nonisolated static func audioDevice(for source: CaptureSource) -> AudioDeviceID? {
        let inputs = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        let usb = usbIDs(inModelID: source.modelID)
        let match = usb.flatMap { ids in inputs.first { $0.modelID.uppercased().hasSuffix(ids) } }
            ?? inputs.first { $0.localizedName == source.name }
        guard let match else { return nil }
        var uid = match.uniqueID as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let status = withUnsafeMutablePointer(to: &uid) {
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    /// A UVC camera's model ID carries its USB vendor and product in decimal ("UVC Camera VendorID_1452 ProductID_4372");
    /// the matching audio device ends with them in hex ("…:05AC:1114").
    nonisolated static func usbIDs(inModelID modelID: String) -> String? {
        func number(after label: String) -> Int? {
            guard let range = modelID.range(of: label) else { return nil }
            return Int(modelID[range.upperBound...].prefix { $0.isNumber })
        }
        guard let vendor = number(after: "VendorID_"), let product = number(after: "ProductID_") else { return nil }
        return String(format: ":%04X:%04X", vendor, product)
    }
    #endif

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
