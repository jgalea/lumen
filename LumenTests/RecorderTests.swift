import AVFoundation
import XCTest
@testable import Lumen

final class RecorderTests: XCTestCase {
    func testAudioBufferBecomesSampleBufferOnTheHostClock() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        pcm.frameLength = 480
        pcm.floatChannelData![0][10] = 0.5

        let host = mach_absolute_time()
        let sample = try XCTUnwrap(Recorder.sampleBuffer(from: pcm, hostTime: host))
        XCTAssertEqual(CMSampleBufferGetNumSamples(sample), 480)
        let pts = CMSampleBufferGetPresentationTimeStamp(sample)
        XCTAssertEqual(pts.timescale, 48_000)
        XCTAssertEqual(pts.seconds, CMClockMakeHostTimeFromSystemUnits(host).seconds, accuracy: 1.0 / 48_000)
        XCTAssertEqual(CMSampleBufferGetDataBuffer(sample).map(CMBlockBufferGetDataLength), 480 * 4 * 2)
    }

    func testEmptyAudioBufferIsSkipped() throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 480))
        XCTAssertNil(Recorder.sampleBuffer(from: pcm, hostTime: mach_absolute_time()))
    }

    func testSurroundAudioIsLeftOut() throws {
        let layout = try XCTUnwrap(AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_MPEG_5_1_A))
        let r = Recorder(audioFormat: AVAudioFormat(standardFormatWithSampleRate: 48_000, channelLayout: layout))
        XCTAssertFalse(r.recordsAudio)
        XCTAssertTrue(Recorder(audioFormat: AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)).recordsAudio)
        XCTAssertFalse(Recorder(audioFormat: nil).recordsAudio)
    }

    func testRecordingWithNoFramesFailsCleanly() async {
        let r = Recorder(audioFormat: nil)
        do {
            _ = try await r.finish()
            XCTFail("expected noFrames")
        } catch Recorder.Failure.noFrames {
        } catch {
            XCTFail("unexpected \(error)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: r.url.path))
    }

    func testRecorderWritesAPlayableMovie() async throws {
        let r = Recorder(audioFormat: nil)
        var pixel: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel)
        let buffer = try XCTUnwrap(pixel)
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        for i in 0..<30 {
            r.appendVideo(buffer, time: start + CMTime(value: CMTimeValue(i), timescale: 30))
            try await Task.sleep(for: .milliseconds(33))
        }
        let url = try await r.finish()
        defer { try? FileManager.default.removeItem(at: url) }
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(duration.seconds, 29.0 / 30.0, accuracy: 0.05)
    }
}
