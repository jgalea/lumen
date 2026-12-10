import AVFoundation
#if canImport(Photos)
import Photos
#endif

/// Writes the card's video, and its audio when passthrough is on, to a movie and saves it to Photos.
final class Recorder: @unchecked Sendable {
    enum Failure: Error {
        case noFrames
        case denied
        case writer
    }

    let url: URL
    private let audioFormat: AVAudioFormat?
    private let queue = DispatchQueue(label: "lumen.recorder", qos: .userInitiated)

    // Touched only on `queue`.
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?
    private var size = (width: 0, height: 0)
    private var startTime: CMTime = .invalid
    private var lastVideoTime: CMTime = .invalid
    private var finished = false

    init(audioFormat: AVAudioFormat?) {
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        url = FileManager.default.temporaryDirectory.appendingPathComponent("Lumen \(stamp).mov")
        if let audioFormat, audioFormat.sampleRate > 0, (1...2).contains(audioFormat.channelCount) {
            self.audioFormat = audioFormat
        } else {
            self.audioFormat = nil
        }
    }

    var recordsAudio: Bool { audioFormat != nil }

    func appendVideo(_ buffer: CVPixelBuffer, time: CMTime) {
        guard time.isValid else { return }
        queue.async { [self] in
            guard !finished else { return }
            if writer == nil {
                begin(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer), at: time)
                // Don't retry a writer that failed to start on every following frame.
                if writer == nil { finished = true; return }
            }
            guard let writer, writer.status == .writing, let videoInput, let adaptor else { return }
            guard !lastVideoTime.isValid || time > lastVideoTime else { return }
            // A mid-recording format change can't go into the same track.
            guard CVPixelBufferGetWidth(buffer) == size.width, CVPixelBufferGetHeight(buffer) == size.height else { return }
            if videoInput.isReadyForMoreMediaData, adaptor.append(buffer, withPresentationTime: time) {
                lastVideoTime = time
            }
        }
    }

    func appendAudio(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        // After a route change the input can come back in another format, which the audio track can't take.
        guard let audioFormat, buffer.format.sampleRate == audioFormat.sampleRate,
              buffer.format.channelCount == audioFormat.channelCount, time.isHostTimeValid,
              let sample = Self.sampleBuffer(from: buffer, hostTime: time.hostTime) else { return }
        queue.async { [self] in
            guard !finished, let writer, writer.status == .writing, let audioInput, startTime.isValid else { return }
            guard CMSampleBufferGetPresentationTimeStamp(sample) >= startTime else { return }
            if audioInput.isReadyForMoreMediaData { audioInput.append(sample) }
        }
    }

    /// Finishes the movie and returns its file, or throws if nothing was written.
    func finish() async throws -> URL {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<URL, Error>) in
            queue.async { [self] in
                finished = true
                guard let writer, writer.status == .writing, lastVideoTime.isValid else {
                    writer?.cancelWriting()
                    try? FileManager.default.removeItem(at: url)
                    cont.resume(throwing: Failure.noFrames)
                    return
                }
                videoInput?.markAsFinished()
                audioInput?.markAsFinished()
                writer.endSession(atSourceTime: lastVideoTime)
                writer.finishWriting { [url] in
                    if writer.status == .completed {
                        cont.resume(returning: url)
                    } else {
                        try? FileManager.default.removeItem(at: url)
                        cont.resume(throwing: Failure.writer)
                    }
                }
            }
        }
    }

    #if os(macOS)
    /// Moves the finished movie into the Lumen folder in Movies.
    static func saveToMovies(_ url: URL) throws {
        let destination: URL
        do {
            destination = try LibraryFolder.newFile(in: .moviesDirectory, extension: "mov")
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw Failure.denied
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw Failure.writer
        }
    }
    #else
    static func saveToPhotos(_ url: URL) async throws {
        defer { try? FileManager.default.removeItem(at: url) }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
        try await PHPhotoLibrary.shared().performChanges {
            let options = PHAssetResourceCreationOptions()
            options.shouldMoveFile = true
            PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: options)
        }
    }
    #endif

    private func begin(width: Int, height: Int, at time: CMTime) {
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { return }
        writer.add(video)

        if let audioFormat {
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                // AAC tops out at 48 kHz; the writer resamples anything higher.
                AVSampleRateKey: min(audioFormat.sampleRate, 48_000),
                AVNumberOfChannelsKey: audioFormat.channelCount,
                AVEncoderBitRateKey: 192_000,
            ])
            audio.expectsMediaDataInRealTime = true
            if writer.canAdd(audio) {
                writer.add(audio)
                audioInput = audio
            }
        }

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: nil)
        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: time)
        self.writer = writer
        self.videoInput = video
        self.adaptor = adaptor
        size = (width, height)
        startTime = time
    }

    /// Wraps a PCM buffer from the audio engine as a sample buffer on the host clock, the clock video frames use.
    static func sampleBuffer(from buffer: AVAudioPCMBuffer, hostTime: UInt64) -> CMSampleBuffer? {
        let rate = buffer.format.sampleRate
        guard buffer.frameLength > 0, rate > 0 else { return nil }
        var description: CMAudioFormatDescription?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: buffer.format.streamDescription, layoutSize: 0, layout: nil,
                                             magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                             formatDescriptionOut: &description) == noErr else { return nil }
        let pts = CMTimeConvertScale(CMClockMakeHostTimeFromSystemUnits(hostTime), timescale: CMTimeScale(rate),
                                     method: .roundHalfAwayFromZero)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                                        presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil,
                                   formatDescription: description, sampleCount: CMItemCount(buffer.frameLength),
                                   sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                   sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample) == noErr,
              let sample,
              CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
                                                             flags: 0, bufferList: buffer.audioBufferList) == noErr
        else { return nil }
        return sample
    }
}
