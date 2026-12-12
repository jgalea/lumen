import AVFoundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif

struct VideoMode: Hashable, Identifiable {
    let width: Int32
    let height: Int32
    let fps: Double

    var id: String { "\(width)x\(height)@\(fps)" }
    var label: String { "\(width)×\(height) · \(Int(fps.rounded())) fps" }
}

/// A camera the Mac can see. Only external, non-virtual ones are picked without the user asking.
struct CaptureSource: Hashable, Identifiable {
    let id: String
    let name: String
    let modelID: String
    let isExternal: Bool
    let isVirtual: Bool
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
    /// Every camera that could be shown, and the one that is.
    private(set) var sources: [CaptureSource] = []
    private(set) var source: CaptureSource?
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
        // Through start, so turning the pattern off asks for camera access if it was never asked.
        didSet { Task { await start() } }
    }

    let frames = FrameBox()

    @ObservationIgnored private let session = AVCaptureSession()
    @ObservationIgnored private let output = AVCaptureVideoDataOutput()
    @ObservationIgnored private let queue = DispatchQueue(label: "lumen.capture", qos: .userInteractive)
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var demo: TestPatternSource?
    @ObservationIgnored private var userPickedMode = false
    @ObservationIgnored private var pickedSourceID = UserDefaults.standard.string(forKey: CaptureManager.pickedSourceKey)
    @ObservationIgnored private var keepAwake: NSObjectProtocol?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private let log = Logger(subsystem: "com.jeangalea.lumen", category: "capture")

    override init() {
        super.init()
        output.alwaysDiscardsLateVideoFrames = true
        applyPixelFormat()
        output.setSampleBufferDelegate(self, queue: queue)
        #if os(iOS)
        session.sessionPreset = .inputPriority
        #endif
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
            #if os(iOS)
            let reason = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int ?? -1
            #else
            let reason = -1
            #endif
            log.notice("Capture interrupted, reason \(reason, privacy: .public)")
            Task { @MainActor in self?.isInterrupted = true }
        })
        observers.append(nc.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: .main) { [weak self] _ in
            log.notice("Capture interruption ended")
            Task { @MainActor in self?.resumed() }
        })
    }

    func start() async {
        // The test pattern needs no camera, so it doesn't ask for access.
        if demoEnabled {
            await refresh()
            return
        }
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

    /// Shows this camera. A pick of an external card is remembered; a built-in camera only holds until quit.
    func select(_ source: CaptureSource) {
        pickedSourceID = source.id
        UserDefaults.standard.set(source.isExternal ? source.id : nil, forKey: Self.pickedSourceKey)
        Task { await refresh() }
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
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "LumenFakeSources") {
                sources = [("Hagibis", true), ("Elgato HD60", true), ("USB Webcam", true)].map {
                    CaptureSource(id: $0.0, name: $0.0, modelID: "", isExternal: $0.1, isVirtual: false)
                }
                source = sources.first
                deviceName = source?.name
            }
            #endif
            return
        }
        stopDemo()

        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else {
            status = .denied
            return
        }
        let available = AVCaptureDevice.DiscoverySession(deviceTypes: Self.deviceTypes, mediaType: .video, position: .unspecified).devices
        sources = available.map(Self.source(for:))
        let found = Self.choose(from: sources, picked: pickedSourceID, current: device?.uniqueID).flatMap { pick in available.first { $0.uniqueID == pick.id } }
        guard let found else {
            stopSession()
            device = nil
            source = nil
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
        #if os(iOS)
        // Only settable before the session starts; without it Split View and Stage Manager pause the picture.
        if !session.isRunning, session.isMultitaskingCameraAccessSupported {
            session.isMultitaskingCameraAccessEnabled = true
        }
        multitaskingEnabled = session.isMultitaskingCameraAccessEnabled
        session.commitConfiguration()
        log.notice("Multitasking camera access supported \(self.session.isMultitaskingCameraAccessSupported, privacy: .public), enabled \(self.multitaskingEnabled, privacy: .public)")
        #else
        session.commitConfiguration()
        #endif
        applyPixelFormat()
        frames.bars.reset()
        frames.signal.reset()
        userPickedMode = false

        device = newDevice
        source = Self.source(for: newDevice)
        deviceName = newDevice.localizedName
        modes = Self.modes(for: newDevice)
        if let best = preferredMode { apply(best, to: newDevice) }

        let running = session
        // Held locked while the session starts, or macOS resets the frame duration to the format's slowest (20 fps here).
        let locked = (try? newDevice.lockForConfiguration()) != nil
        queue.async {
            running.startRunning()
            if locked { newDevice.unlockForConfiguration() }
        }
        setKeepAwake(true)
        status = .running
    }

    private func apply(_ mode: VideoMode, to device: AVCaptureDevice) {
        let matches = device.formats.lazy.compactMap { format -> (AVCaptureDevice.Format, AVFrameRateRange)? in
            let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard d.width == mode.width, d.height == mode.height,
                  let range = format.videoSupportedFrameRateRanges.first(where: { $0.maxFrameRate.rounded() == mode.fps })
            else { return nil }
            return (format, range)
        }
        guard let (format, range) = matches.first else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = format
            // The card's own duration: macOS throws when asked for 1/60 s and the card offers 1/60.00024 s.
            let duration = range.minFrameDuration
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
        setKeepAwake(false)
    }

    /// Stops the screen sleeping while there's a picture to watch.
    private func setKeepAwake(_ on: Bool) {
        #if canImport(UIKit)
        UIApplication.shared.isIdleTimerDisabled = on
        #else
        if on, keepAwake == nil {
            keepAwake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Showing the capture card")
        } else if !on, let keepAwake {
            ProcessInfo.processInfo.endActivity(keepAwake)
            self.keepAwake = nil
        }
        #endif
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
        setKeepAwake(true)
        status = .demo
    }

    private func stopDemo() {
        guard let demo else { return }
        demo.stop()
        self.demo = nil
        frames.clear()
    }

    nonisolated static let pickedSourceKey = "captureSource"

    #if os(macOS)
    /// The Mac also lists its own cameras and Continuity Camera, so the user can pick one when no card is attached.
    nonisolated static let deviceTypes: [AVCaptureDevice.DeviceType] = [.external, .builtInWideAngleCamera, .continuityCamera]
    #else
    nonisolated static let deviceTypes: [AVCaptureDevice.DeviceType] = [.external]
    #endif

    nonisolated static func source(for device: AVCaptureDevice) -> CaptureSource {
        #if os(macOS)
        let isVirtual = device.transportType == Int32(bitPattern: 0x7669_7274) // 'virt'
        #else
        let isVirtual = false
        #endif
        return CaptureSource(id: device.uniqueID, name: device.localizedName, modelID: device.modelID,
                             isExternal: device.deviceType == .external, isVirtual: isVirtual)
    }

    /// The camera the user picked while it's there, then the one already showing, so plugging in another camera
    /// doesn't take the picture away, otherwise the first external capture device.
    /// Virtual cameras and the Mac's own cameras wait to be picked.
    nonisolated static func choose(from sources: [CaptureSource], picked: String?, current: String? = nil) -> CaptureSource? {
        for id in [picked, current].compactMap({ $0 }) {
            if let match = sources.first(where: { $0.id == id }) { return match }
        }
        return sources.first { $0.isExternal && !$0.isVirtual }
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

    /// The highest frame rate among modes of 720p or larger. A card that sends 1080p at 50 fps or more keeps 1080p:
    /// on one, 720p arrived no sooner and only cost sharpness. Slower cards get the smallest mode, since less data crosses USB.
    nonisolated static func lowestLatencyMode(in modes: [VideoMode]) -> VideoMode? {
        let usable = modes.filter { $0.width >= 1280 && $0.height >= 720 }
        guard let fps = usable.map(\.fps).max() else { return preferredMode(in: modes) }
        let fastest = usable.filter { $0.fps == fps }
        return fastest.first { $0.width == 1920 && $0.height == 1080 && $0.fps >= 50 }
            ?? fastest.min { $0.width * $0.height < $1.width * $1.height }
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
