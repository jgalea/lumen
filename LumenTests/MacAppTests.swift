#if os(macOS)
import AppKit
import AVFoundation
import XCTest
@testable import Lumen

@MainActor
final class MacAppTests: XCTestCase {
    func testQuittingWhileRecordingSavesBeforeQuitting() async {
        let delegate = AppDelegate()
        var steps: [String] = []
        let replied = expectation(description: "quit goes ahead")
        delegate.finishRecording = { steps.append("saved") }
        delegate.replyToTerminate = { steps.append("quit \($0)"); replied.fulfill() }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateLater)
        await fulfillment(of: [replied], timeout: 2)
        XCTAssertEqual(steps, ["saved", "quit true"])
        XCTAssertNil(delegate.finishRecording)
    }

    func testQuittingWithoutARecordingIsImmediate() {
        let delegate = AppDelegate()
        delegate.replyToTerminate = { _ in XCTFail("nothing to wait for") }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApp), .terminateNow)
    }

    func testDraggingThePictureMovesTheWindowOnlyWhenNotZoomed() {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 270), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let probe = WindowControl.Probe()
        window.contentView?.addSubview(probe)
        for zoomed in [false, true, false] {
            probe.wanted = WindowControl(aspect: CGSize(width: 16, height: 9), floating: false, chromeVisible: true, zoomed: zoomed)
            probe.apply()
            XCTAssertEqual(window.isMovableByWindowBackground, !zoomed, "zoomed \(zoomed)")
        }
    }
}

final class AudioRingTests: XCTestCase {
    private let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
    private var next: Float = 0

    /// Stereo frames numbered in order, the right channel negative.
    private func numbered(_ frames: Int) -> AVAudioPCMBuffer {
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        buffer.frameLength = AVAudioFrameCount(frames)
        for i in 0..<frames {
            buffer.floatChannelData![0][i] = next
            buffer.floatChannelData![1][i] = -next
            next += 1
        }
        return buffer
    }

    private func read(_ ring: AudioRing, _ frames: Int) -> (left: [Float], right: [Float]) {
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
        out.frameLength = AVAudioFrameCount(frames)
        ring.read(into: out.mutableAudioBufferList, frames: frames)
        return (Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: frames)),
                Array(UnsafeBufferPointer(start: out.floatChannelData![1], count: frames)))
    }

    func testWaitsForABufferInHandThenPlaysInOrder() {
        let ring = AudioRing(channels: 2, sampleRate: 48_000)
        ring.write(numbered(512))
        XCTAssertEqual(read(ring, 512).left, Array(repeating: 0, count: 512))
        ring.write(numbered(512))
        let played = read(ring, 512)
        XCTAssertEqual(played.left, (0..<512).map(Float.init))
        XCTAssertEqual(played.right, (0..<512).map { -Float($0) })
        XCTAssertEqual(read(ring, 512).left, (512..<1024).map(Float.init))
    }

    func testCardRunningAheadDropsTheOldestAudio() {
        let ring = AudioRing(channels: 2, sampleRate: 48_000)
        ring.write(numbered(512))
        _ = read(ring, 512)
        for _ in 0..<20 { ring.write(numbered(512)) }
        XCTAssertLessThanOrEqual(ring.count, 2048)
        let played = read(ring, 512)
        XCTAssertEqual(played.left.last, next - 1 - Float(ring.count), "keeps the newest audio")
    }

    func testRunningDryPlaysWhatsLeftThenWaitsAgain() {
        let ring = AudioRing(channels: 2, sampleRate: 48_000)
        ring.write(numbered(512))
        _ = read(ring, 768)
        ring.write(numbered(512))
        ring.write(numbered(512))
        XCTAssertEqual(read(ring, 768).left, (0..<768).map(Float.init))
        XCTAssertEqual(read(ring, 768).left, (768..<1536).map(Float.init))
        ring.write(numbered(256))
        XCTAssertEqual(read(ring, 768).left, (1536..<1792).map(Float.init) + Array(repeating: 0, count: 512))
        ring.write(numbered(512))
        XCTAssertEqual(read(ring, 768).left, Array(repeating: 0, count: 768), "waits for enough to play smoothly")
    }
}
#endif
