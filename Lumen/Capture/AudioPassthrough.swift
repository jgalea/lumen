import AVFoundation

/// Routes the capture card's USB audio input straight to the speakers.
@MainActor
final class AudioPassthrough {
    private let engine = AVAudioEngine()
    private var routeObserver: NSObjectProtocol?
    private(set) var isRunning = false

    var volume: Float = 1 {
        didSet { engine.mainMixerNode.outputVolume = volume }
    }

    init() {
        routeObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRunning else { return }
                self.stop()
                await self.start()
            }
        }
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
        engine.connect(input, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = volume
        do {
            try engine.start()
            isRunning = true
        } catch {
            engine.disconnectNodeOutput(input)
        }
    }

    func stop() {
        guard isRunning else { return }
        engine.stop()
        engine.disconnectNodeOutput(engine.inputNode)
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
