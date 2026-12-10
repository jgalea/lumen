import AVFoundation
import Observation
import UIKit
import os

struct VideoMode: Hashable, Identifiable {
    let width: Int32
    let height: Int32
    let fps: Double

    var id: String { "\(width)x\(height)@\(fps)" }
    var label: String { "\(width)×\(height) · \(Int(fps.rounded())) fps" }
}

@Observable
@MainActor
final class CaptureManager: NSObject {
    enum Status: Equatable {
        case idle
        case needsPermission
        case denied
        case waitingForDevice
        case running
        case demo
    }

    private(set) var status: Status = .idle
    private(set) var deviceName: String?
    private(set) var modes: [VideoMode] = []
    private(set) var activeMode: VideoMode?
    /// Whether capture keeps running in Split View, Slide Over, Stage Manager and Picture in Picture.
    private(set) var multitaskingEnabled = false
    /// The system paused the session, for example for Split View without multitasking access or another app using the camera.
    private(set) var isInterrupted = false
    /// MetalFX needs RGB frames; otherwise the card's own YUV frames skip a conversion step.
    var prefersRGB = false {
        didSet { if prefersRGB != oldValue { applyPixelFormat() } }
    }
    /// Game Mode picks the format that reaches the screen soonest, unless the user chose one by hand.
    var prefersLowLatency = false {
        didSet {
            guard prefersLowLatency != oldValue, !userPickedMode, let device else { return }
            if let best = preferredMode { apply(best, to: device) }
        }
    }
    var demoEnabled = false {
        didSet { Task { await refresh() } }
    }

    let frames = FrameBox()

    @ObservationIgnored private let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCaptureVideoDataOutput()
    @ObservationIgnored private let queue = DispatchQueue(label: "lumen.capture", qos: .userInteractive)
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var demo: TestPatternSource?
    @ObservationIgnored private var userPickedMode = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.jeangalea.lumen", category: "capture")

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        applyPixelFormat()
        output.setSampleBufferDelegate(self, queue: queue)
        session.sessionPreset = .inputPriority
        if session.canAddOutput(output) { session.addOutput(output) }

        let nc = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            })
        }
        // Logged so a device test can tell whether the background or another app paused the card.
        let log = self.log
        observers.append(nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int ?? -1
            log.notice("Capture interrupted, reason \(reason, privacy: .public)")
            Task { @MainActor in self?.isInterrupted = true }
        })
        observers.append(nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            log.notice("Capture interruption ended")
            Task { @MainActor in self?.resumed() }
        })
    }

    func start() async {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            status = .needsPermission
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .denied, .restricted:
            status = .denied
        default:
            break
        }
        await refresh()
    }

    func select(_ mode: VideoMode) {
        guard let device else { return }
        userPickedMode = true
        apply(mode, to: device)
    }

    private var preferredMode: VideoMode? {
        prefersLowLatency ? Self.lowestLatencyMode(in: modes) : Self.preferredMode(in: modes)
    }

    private func refresh() async {
        if demoEnabled {
            stopSession()
            startDemo()
            status = .demo
            return
        }
        stopDemo()

        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            status = .denied
            return
        }
        let found = AVCaptureDevice.DiscoverySession(deviceTypes: [.external], mediaType: .video, position: .unspecified).devices.first
        guard let found else {
            stopSession()
            device = nil
            deviceName = nil
            modes = []
            activeMode = nil
            status = .waitingForDevice
            return
        }
        if found.uniqueID == device?.uniqueID, session.isRunning {
            status = .running
            return
        }
        attach(found)
    }

    private func attach(_ newDevice: AVCaptureDevice) {
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if let input = try? AVCaptureDeviceInput(device: newDevice), session.canAddInput(input) {
            session.addInput(input)
        }
        // Only settable before the session starts; without it Split View and Stage Manager pause the picture.
        if !session.isRunning, session.isMultitaskingCameraAccessSupported {
            session.isMultitaskingCameraAccessEnabled = true
        }
        multitaskingEnabled = session.isMultitaskingCameraAccessEnabled
        session.commitConfiguration()
        log.notice("Multitasking camera access supported \(self.session.isMultitaskingCameraAccessSupported, privacy: .public), enabled \(self.multitaskingEnabled, privacy: .public)")
        applyPixelFormat()
        frames.bars.reset()
        frames.signal.reset()
        userPickedMode = false

        device = newDevice
        deviceName = newDevice.localizedName
        modes = Self.modes(for: newDevice)
        if let best = preferredMode { apply(best, to: newDevice) }

        let running = session
        queue.async { running.startRunning() }
        UIApplication.shared.isIdleTimerDisabled = true
        status = .running
    }

    private func apply(_ mode: VideoMode, to device: AVCaptureDevice) {
        guard let format = device.formats.first(where: {
            let d = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
            return d.width == mode.width && d.height == mode.height
                && $0.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= mode.fps - 0.01 }
        }) else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            let duration = CMTime(value: 1000, timescale: CMTimeScale(mode.fps * 1000))
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
            frames.bars.reset()
            frames.signal.reset()
            activeMode = mode
        } catch {
            activeMode = nil
        }
    }

    /// Frames stopped while the session was paused; the card gets a fresh grace period before the picture is judged.
    private func resumed() {
        isInterrupted = false
        frames.signal.reset()
    }

    private func applyPixelFormat() {
        let yuv = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let type = !prefersRGB && output.availableVideoPixelFormatTypes.contains(yuv) ? yuv : kCVPixelFormatType_32BGRA
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: type]
    }

    private func stopSession() {
        let session = self.session
        if session.isRunning { queue.async { session.stopRunning() } }
        isInterrupted = false
        frames.clear()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func startDemo() {
        // A permission check can land after the pattern started; the pattern still owns the screen.
        guard demo == nil else {
            status = .demo
            return
        }
        let source = TestPatternSource(frames: frames)
        source.start()
        demo = source
        deviceName = "Test Pattern"
        modes = []
        activeMode = VideoMode(width: Int32(TestPatternSource.size.width), height: Int32(TestPatternSource.size.height), fps: 60)
        UIApplication.shared.isIdleTimerDisabled = true
        status = .demo
    }

    private func stopDemo() {
        guard let demo else { return }
        demo.stop()
        self.demo = nil
        frames.clear()
    }

    nonisolated static func modes(for device: AVCaptureDevice) -> [VideoMode] {
        var set = Set<VideoMode>()
        for format in device.formats {
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            for range in format.videoSupportedFrameRateRanges {
                set.insert(VideoMode(width: d.width, height: d.height, fps: range.maxFrameRate.rounded()))
            }
        }
        return set.sorted { ($0.width * $0.height, $0.fps) > ($1.width * $1.height, $1.fps) }
    }

    /// 1080p at the highest frame rate, falling back to the largest mode the card offers.
    nonisolated static func preferredMode(in modes: [VideoMode]) -> VideoMode? {
        modes.filter { $0.width == 1920 && $0.height == 1080 }.max { $0.fps < $1.fps } ?? modes.first
    }

    /// The smallest mode at the highest frame rate among those of 720p or larger, since less data crosses USB.
    nonisolated static func lowestLatencyMode(in modes: [VideoMode]) -> VideoMode? {
        let usable = modes.filter { $0.width >= 1280 && $0.height >= 720 }
        guard let fps = usable.map(\.fps).max() else { return preferredMode(in: modes) }
        return usable.filter { $0.fps == fps }.min { $0.width * $0.height < $1.width * $1.height }
    }
}

extension CaptureManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        frames.put(buffer, time: CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        frames.bars.offer(buffer)
        frames.signal.offer(buffer)
    }

    nonisolated func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frames.noteDropped()
    }
}
