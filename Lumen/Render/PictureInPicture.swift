import AVKit
import Observation
import SwiftUI
import os

/// Floats the live picture over other apps. Frames go from the capture card straight into an
/// AVSampleBufferDisplayLayer, so the floating window shows the card's picture without the look settings.
@Observable
@MainActor
final class PictureInPicture: NSObject {
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    private(set) var isPossible = false
    /// True from the moment PiP is asked for until it has fully stopped, so the main view can step aside.
    private(set) var isActive = false

    let layer: AVSampleBufferDisplayLayer
    private let frames: FrameBox
    private let feeder: SampleBufferFeeder
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var possibleObservation: NSKeyValueObservation?
    /// Set once the system says PiP is starting; until then a request can still come to nothing.
    @ObservationIgnored private var confirmed = false
    @ObservationIgnored private var attempt = 0
    @ObservationIgnored private let log = Logger(subsystem: "com.jeangalea.lumen", category: "pip")

    init(frames: FrameBox) {
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        self.layer = layer
        self.frames = frames
        feeder = SampleBufferFeeder(renderer: layer.sampleBufferRenderer)
        super.init()
        guard Self.isSupported else { return }
        let controller = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: layer, playbackDelegate: self))
        controller.delegate = self
        controller.requiresLinearPlayback = true
        possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
            let possible = controller.isPictureInPicturePossible
            Task { @MainActor in self?.isPossible = possible }
        }
        self.controller = controller
    }

    func start() {
        guard let controller, !isActive else { return }
        beginFeeding()
        controller.startPictureInPicture()
        attempt &+= 1
        let attempt = self.attempt
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.abandon(attempt)
        }
    }

    func stop() {
        controller?.stopPictureInPicture()
        if isActive, !confirmed { finish() }
    }

    /// The system doesn't always answer a start request, so a request it never confirmed brings the main view back.
    private func abandon(_ attempt: Int) {
        guard attempt == self.attempt, isActive, !confirmed, controller?.isPictureInPictureActive != true else { return }
        log.error("Picture in Picture didn't start")
        finish()
    }

    /// Frames only flow into the layer while PiP is up; the rest of the time it sits empty behind the video.
    private func beginFeeding() {
        guard !isActive else { return }
        isActive = true
        let feeder = self.feeder
        frames.setObserver({ [weak frames] in
            guard let latest = frames?.latest(), let buffer = latest.buffer else { return }
            feeder.enqueue(buffer, time: latest.time)
        }, for: self)
        let latest = frames.latest()
        if let buffer = latest.buffer { feeder.enqueue(buffer, time: latest.time) }
    }

    private func finish() {
        frames.setObserver(nil, for: self)
        feeder.flush()
        confirmed = false
        isActive = false
    }
}

extension PictureInPicture: AVPictureInPictureControllerDelegate {
    /// Also covers the system starting PiP by itself, for example when Lumen goes to the background.
    nonisolated func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MainActor.assumeIsolated {
            confirmed = true
            beginFeeding()
        }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        MainActor.assumeIsolated {
            log.error("Picture in Picture failed to start: \(String(describing: error), privacy: .public)")
            finish()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

extension PictureInPicture: AVPictureInPictureSampleBufferPlaybackDelegate {
    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool) {}

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ pictureInPictureController: AVPictureInPictureController) -> CMTimeRange {
        CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ pictureInPictureController: AVPictureInPictureController) -> Bool {
        false
    }

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {}

    nonisolated func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion completionHandler: @escaping () -> Void) {
        completionHandler()
    }
}

/// Wraps capture frames as sample buffers for the PiP layer, from the capture queue or the main thread.
final class SampleBufferFeeder: @unchecked Sendable {
    private let renderer: AVSampleBufferVideoRenderer
    private let format = OSAllocatedUnfairLock<CMVideoFormatDescription?>(initialState: nil)

    init(renderer: AVSampleBufferVideoRenderer) {
        self.renderer = renderer
    }

    func enqueue(_ buffer: CVPixelBuffer, time: CMTime) {
        format.withLockUnchecked { format in
            guard let sample = Self.sampleBuffer(buffer, time: time, format: &format) else { return }
            if renderer.status == .failed || renderer.requiresFlushToResumeDecoding { renderer.flush() }
            renderer.enqueue(sample)
        }
    }

    func flush() {
        format.withLock { _ in renderer.flush(removingDisplayedImage: true, completionHandler: nil) }
    }

    /// Wraps the frame without copying it. The format description is reused while the size and pixel format stay the same.
    static func sampleBuffer(_ buffer: CVPixelBuffer, time: CMTime, format: inout CMVideoFormatDescription?) -> CMSampleBuffer? {
        if format.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: buffer) }) ?? true {
            format = try? CMVideoFormatDescription(imageBuffer: buffer)
        }
        guard let format else { return nil }
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        guard let sample = try? CMSampleBuffer(imageBuffer: buffer, formatDescription: format, sampleTiming: timing) else { return nil }
        sample.sampleAttachments[0][.displayImmediately] = true
        return sample
    }
}

/// Hosts the PiP layer behind the video, so the system can animate the picture into its floating window and back.
struct PictureInPictureLayerView: UIViewRepresentable {
    let pip: PictureInPicture

    func makeUIView(context: Context) -> LayerHost {
        let view = LayerHost()
        view.isUserInteractionEnabled = false
        view.layer.addSublayer(pip.layer)
        view.hosted = pip.layer
        return view
    }

    func updateUIView(_ view: LayerHost, context: Context) {}

    final class LayerHost: UIView {
        var hosted: CALayer?

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hosted?.frame = bounds
            CATransaction.commit()
        }
    }
}
