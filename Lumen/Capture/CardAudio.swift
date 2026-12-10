#if os(macOS)
import AVFoundation
import os

/// The capture card's audio on the Mac, read through its own capture session. The audio engine's input and output
/// share one device on the Mac, so pointing the engine's input at the card would take the sound off the speakers;
/// instead the engine only plays, from `node`, and stays on the default output.
final class CardAudio: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    typealias Delivery = @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void

    let format: AVAudioFormat
    let node: AVAudioSourceNode

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let queue = DispatchQueue(label: "lumen.audio", qos: .userInteractive)
    private let control = DispatchQueue(label: "lumen.audio.session", qos: .userInitiated)
    private let ring: AudioRing
    private let deliver: Delivery

    /// The card's own channels and rate, up to stereo, which is what the recorder takes.
    init?(device: AVCaptureDevice, deliver: @escaping Delivery) {
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input),
              let native = CMAudioFormatDescriptionGetStreamBasicDescription(device.activeFormat.formatDescription)?.pointee,
              native.mSampleRate > 0, native.mChannelsPerFrame > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: native.mSampleRate,
                                         channels: min(native.mChannelsPerFrame, 2))
        else { return nil }
        self.format = format
        self.deliver = deliver
        let ring = AudioRing(channels: Int(format.channelCount), sampleRate: format.sampleRate)
        self.ring = ring
        node = AVAudioSourceNode(format: format) { _, _, frames, list in
            ring.read(into: list, frames: Int(frames))
            return noErr
        }
        super.init()

        session.addInput(input)
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: true,
            AVLinearPCMIsBigEndianKey: false,
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return nil }
        session.addOutput(output)
    }

    /// Starting and stopping a capture session blocks, so both happen off the main thread, in order.
    func start() {
        control.async { [session] in session.startRunning() }
    }

    func stop() {
        control.async { [session, ring] in
            session.stopRunning()
            ring.clear()
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = Self.pcmBuffer(from: sampleBuffer, format: format) else { return }
        ring.write(buffer)
        // Video frames carry host-clock times; the recorder lines the audio up with them on the same clock.
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let host = CMSyncConvertTime(pts, from: session.synchronizationClock ?? CMClockGetHostTimeClock(), to: CMClockGetHostTimeClock())
        deliver(buffer, AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(host)))
    }

    static func pcmBuffer(from sample: CMSampleBuffer, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, let description = CMSampleBufferGetFormatDescription(sample),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              asbd.mSampleRate == format.sampleRate, asbd.mChannelsPerFrame == format.channelCount,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(frames),
                                                         into: buffer.mutableAudioBufferList) == noErr else { return nil }
        return buffer
    }
}

/// Audio on its way from the capture queue to the engine's render thread, which run on different clocks.
/// Playback starts once a little has gathered, enough to ride out the gaps between captured buffers, and when
/// the card runs ahead of the speakers the oldest audio goes, so the delay never builds up.
final class AudioRing: @unchecked Sendable {
    private struct State {
        var start = 0
        var count = 0
        var playing = false
        var largestWrite = 0
        var largestRead = 0
    }

    let channels: Int
    let capacity: Int
    private let samples: UnsafeMutablePointer<Float>
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(channels: Int, sampleRate: Double) {
        self.channels = channels
        capacity = max(Int(sampleRate), 4096)
        samples = .allocate(capacity: channels * capacity)
        samples.initialize(repeating: 0, count: channels * capacity)
    }

    deinit {
        samples.deallocate()
    }

    /// Frames waiting to play.
    var count: Int { state.withLock { $0.count } }

    func clear() {
        state.withLock { $0 = State() }
    }

    func write(_ buffer: AVAudioPCMBuffer) {
        guard let data = buffer.floatChannelData else { return }
        let frames = min(Int(buffer.frameLength), capacity)
        let skip = Int(buffer.frameLength) - frames
        let sourceChannels = Int(buffer.format.channelCount)
        state.withLockUnchecked { s in
            s.largestWrite = max(s.largestWrite, frames)
            var position = (s.start + s.count) % capacity
            var done = 0
            while done < frames {
                let run = min(frames - done, capacity - position)
                for ch in 0..<channels {
                    (samples + ch * capacity + position).update(from: data[min(ch, sourceChannels - 1)] + skip + done, count: run)
                }
                done += run
                position = (position + run) % capacity
            }
            s.count += frames
            let target = min(Self.target(s), capacity)
            if s.count > min(capacity, 2 * target) {
                s.start = (s.start + s.count - target) % capacity
                s.count = target
            }
        }
    }

    /// Fills the engine's buffers, with silence while not enough has arrived.
    func read(into list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        state.withLockUnchecked { s in
            s.largestRead = max(s.largestRead, frames)
            if !s.playing, s.count >= Self.target(s) { s.playing = true }
            let available = s.playing ? min(frames, s.count) : 0
            for (ch, buffer) in buffers.enumerated() {
                guard let out = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let channel = samples + min(ch, channels - 1) * capacity
                var position = s.start
                var done = 0
                while done < available {
                    let run = min(available - done, capacity - position)
                    (out + done).update(from: channel + position, count: run)
                    done += run
                    position = (position + run) % capacity
                }
                (out + available).update(repeating: 0, count: frames - available)
            }
            s.start = (s.start + available) % capacity
            s.count -= available
            if available < frames { s.playing = false }
        }
    }

    /// One captured buffer plus one render cycle: the least that keeps the speakers fed.
    private static func target(_ s: State) -> Int {
        max(s.largestWrite + s.largestRead, 256)
    }
}
#endif
