import AVFoundation
import Metal
import XCTest
@testable import Lumen

final class RecordingCodecTests: XCTestCase {
    func testProResIsOfferedOnlyWithAnEncoder() {
        XCTAssertEqual(RecordingCodec.offered(encoders: []), [.hevc])
        XCTAssertEqual(RecordingCodec.offered(encoders: [kCMVideoCodecType_HEVC]), [.hevc])
        XCTAssertEqual(RecordingCodec.offered(encoders: [kCMVideoCodecType_AppleProRes422]), [.hevc, .proRes422])
        XCTAssertEqual(RecordingCodec.offered(encoders: [kCMVideoCodecType_AppleProRes422Proxy, kCMVideoCodecType_AppleProRes422,
                                                         kCMVideoCodecType_AppleProRes422HQ, kCMVideoCodecType_H264]),
                       [.hevc, .proRes422Proxy, .proRes422, .proRes422HQ])
    }

    func testThisDeviceOffersHEVCFirst() {
        XCTAssertEqual(RecordingCodec.available.first, .hevc)
        #if os(macOS)
        XCTAssertTrue(RecordingCodec.available.contains(.proRes422))
        #endif
    }

    func testASavedCodecThisDeviceLacksRecordsHEVC() {
        XCTAssertEqual(RecordingCodec.proRes422HQ.resolved(in: [.hevc]), .hevc)
        XCTAssertEqual(RecordingCodec.proRes422.resolved(in: [.hevc, .proRes422]), .proRes422)
        XCTAssertEqual(RecordingCodec.hevc.resolved(in: [.hevc]), .hevc)
    }

    func testProResSizesMatchApplesDataRates() {
        func mbps(_ codec: RecordingCodec) -> Double {
            codec.bytesPerMinute(width: 1920, height: 1080, fps: 29.97) * 8 / 60 / 1_000_000
        }
        XCTAssertEqual(mbps(.proRes422Proxy), 45, accuracy: 1)
        XCTAssertEqual(mbps(.proRes422), 147, accuracy: 1)
        XCTAssertEqual(mbps(.proRes422HQ), 220, accuracy: 1)
        XCTAssertLessThan(mbps(.hevc), mbps(.proRes422Proxy))
        XCTAssertEqual(RecordingCodec.proRes422.bytesPerMinute(width: 1920, height: 1080, fps: 60),
                       2 * RecordingCodec.proRes422.bytesPerMinute(width: 1920, height: 1080, fps: 30), accuracy: 1)
        XCTAssertTrue(RecordingCodec.proRes422.storageText(width: 1920, height: 1080, fps: 60).hasSuffix("GB a minute"))
    }

    func testRecordingChoicesAreSavedAndDefaultToTheLookInHEVC() throws {
        let name = "RecordingCodecTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let fresh = DisplaySettings(defaults: defaults)
        XCTAssertTrue(fresh.recordWithLook)
        XCTAssertEqual(fresh.recordingCodec, .hevc)

        fresh.recordWithLook = false
        fresh.recordingCodec = .proRes422HQ
        let reloaded = DisplaySettings(defaults: defaults)
        XCTAssertFalse(reloaded.recordWithLook)
        XCTAssertEqual(reloaded.recordingCodec, .proRes422HQ)

        // Settings saved before recording options existed.
        defaults.set(Data(#"{"showStats":true}"#.utf8), forKey: DisplaySettings.key)
        let older = DisplaySettings(defaults: defaults)
        XCTAssertTrue(older.showStats)
        XCTAssertTrue(older.recordWithLook)
        XCTAssertEqual(older.recordingCodec, .hevc)
    }
}

final class RecordLookTests: XCTestCase {
    private var everyAid: CameraTools {
        var c = CameraTools()
        c.peaking = true
        c.zebras = true
        c.falseColor = true
        c.waveform = true
        c.guides = true
        c.safeAreas = true
        c.desqueeze = .x150
        c.lut = true
        c.lutName = "Show.cube"
        return c
    }

    private func arcade() -> Look {
        SavedLook.builtIn.first { $0.name == "Arcade CRT" }!.look
    }

    func testRecordingKeepsTheLookAndDropsTheMonitoringAids() {
        let screen = RenderConfig(look: arcade(), camera: everyAid, luminance: 1.6, flipHorizontal: true,
                                  zoom: 2.5, pan: CGPoint(x: 0.2, y: 0.1), frozen: true)
        let recorded = screen.recorded
        XCTAssertFalse(recorded.camera.peaking)
        XCTAssertFalse(recorded.camera.zebras)
        XCTAssertFalse(recorded.camera.falseColor)
        XCTAssertFalse(recorded.camera.waveform)
        XCTAssertFalse(recorded.camera.guides)
        XCTAssertTrue(recorded.camera.lut)
        XCTAssertEqual(recorded.camera.lutName, "Show.cube")
        XCTAssertEqual(recorded.camera.desqueeze, .x150)
        XCTAssertEqual(recorded.look, arcade())
        XCTAssertTrue(recorded.flipHorizontal)
        XCTAssertEqual(recorded.zoom, 1)
        XCTAssertEqual(recorded.pan, .zero)
        XCTAssertEqual(recorded.luminance, 1)
        XCTAssertFalse(recorded.frozen)
    }

    func testRecordedUniformsCarryTheLookButNoOverlay() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 36, mipmapped: false)
        let source = try XCTUnwrap(device.makeTexture(descriptor: desc))
        let placement = Placement(dest: CGRect(x: 0, y: 0, width: 1440, height: 1080), uv: CGRect(x: 0, y: 0, width: 1, height: 1))
        let screen = RenderConfig(look: arcade(), camera: everyAid)
        func uniforms(_ config: RenderConfig) -> Uniforms {
            Renderer.uniforms(config: config, lut: nil, falseColorCount: 6, source: source, placement: placement)
        }

        let onScreen = uniforms(screen)
        XCTAssertGreaterThan(onScreen.peaking, 0)
        XCTAssertGreaterThan(onScreen.zebra, 0)
        XCTAssertEqual(onScreen.falseColor, 1)

        let recorded = uniforms(screen.recorded)
        XCTAssertEqual(recorded.peaking, 0)
        XCTAssertEqual(recorded.zebra, 0)
        XCTAssertEqual(recorded.falseColor, 0)
        XCTAssertEqual(recorded.crt, 1)
        XCTAssertEqual(recorded.scanlines, arcade().retro.scanlines)
        XCTAssertEqual(recorded.mask, arcade().retro.mask)
        XCTAssertEqual(recorded.luminance, 1)
    }

    func testOnlyALookThatChangesThePictureIsDrawn() {
        for saved in SavedLook.builtIn {
            XCTAssertEqual(RenderConfig(look: saved.look).changesPicture, saved.name != "Clean", saved.name)
        }
        var pixelPerfect = Look()
        pixelPerfect.scaleMode = .integer
        pixelPerfect.sharpPixels = true
        XCTAssertFalse(RenderConfig(look: pixelPerfect).changesPicture)

        var withLUT = CameraTools()
        withLUT.lut = true
        XCTAssertFalse(RenderConfig(camera: withLUT).changesPicture, "a LUT switched on with no file chosen")
        withLUT.lutName = "Show.cube"
        XCTAssertTrue(RenderConfig(camera: withLUT).changesPicture)
        XCTAssertTrue(RenderConfig(flipHorizontal: true).changesPicture)

        var aidsOnly = everyAid
        aidsOnly.lut = false
        aidsOnly.desqueeze = .off
        XCTAssertFalse(RenderConfig(camera: aidsOnly).changesPicture, "camera aids alone keep the camera's own frames")
    }

    func testRecordedFrameSize() {
        func size(_ w: CGFloat, _ h: CGFloat, _ config: RenderConfig, content: CGRect = BarDetector.full) -> [Int] {
            let s = RecordRenderer.size(source: CGSize(width: w, height: h), config: config, content: content)
            return [s.width, s.height]
        }
        XCTAssertEqual(size(640, 360, RenderConfig(look: arcade())), [1440, 1080])
        var retroWide = Look()
        retroWide.retro.enabled = true
        XCTAssertEqual(size(640, 360, RenderConfig(look: retroWide)), [1920, 1080])
        XCTAssertEqual(size(1920, 1080, RenderConfig(look: retroWide)), [1920, 1080])
        XCTAssertEqual(size(3840, 2160, RenderConfig(look: retroWide)), [3840, 2160])

        var handheld = Look()
        handheld.scaleMode = .integer
        handheld.lcd.enabled = true
        XCTAssertEqual(size(720, 480, RenderConfig(look: handheld)), [2160, 1440], "Pixel Perfect scales 480 lines by 3")
        XCTAssertEqual(size(640, 360, RenderConfig(look: handheld)), [1920, 1080])

        var squeezed = CameraTools()
        squeezed.desqueeze = .x200
        XCTAssertEqual(size(1920, 1080, RenderConfig(look: retroWide, camera: squeezed)), [3840, 1080])

        let letterboxed = CGRect(x: 0, y: 0.125, width: 1, height: 0.75)
        XCTAssertEqual(size(1920, 1080, RenderConfig(look: retroWide), content: letterboxed), [2560, 1080])

        for s in [size(1366, 769, RenderConfig(look: arcade())), size(1001, 563, RenderConfig(look: retroWide))] {
            XCTAssertEqual(s[0] % 2, 0)
            XCTAssertEqual(s[1] % 2, 0)
        }
    }

    // MARK: Drawing

    private func pattern(width: Int = 64, height: Int = 36) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        let buffer = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(buffer, [])
        let row = CVPixelBufferGetBytesPerRow(buffer)
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let p = base + y * row + x * 4
                // A bright ramp with hard edges, so zebras, peaking and false colour would all mark it.
                let v = UInt8(x % 8 < 4 ? 250 : (x * 255 / width))
                p[0] = v; p[1] = UInt8(y * 255 / height); p[2] = v; p[3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    private func draw(_ config: RenderConfig, source: CVPixelBuffer) throws -> [UInt8] {
        let renderer = try XCTUnwrap(RecordRenderer(config: config, bars: BarDetector()))
        let size = renderer.size(for: source)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, size.width, size.height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &made)
        let target = try XCTUnwrap(made)
        XCTAssertTrue(renderer.render(source, into: target))
        CVPixelBufferLockBaseAddress(target, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(target, .readOnly) }
        let bytes = CVPixelBufferGetBytesPerRow(target) * size.height
        return Array(UnsafeBufferPointer(start: CVPixelBufferGetBaseAddress(target)!.assumingMemoryBound(to: UInt8.self), count: bytes))
    }

    func testDrawnFramesNeverShowTheMonitoringAids() throws {
        let source = try pattern()
        let look = RenderConfig(look: arcade())
        var aids = everyAid
        aids.lut = false
        aids.desqueeze = .off
        let withAids = RenderConfig(look: arcade(), camera: aids)

        let plain = try draw(look, source: source)
        XCTAssertEqual(try draw(withAids, source: source), plain)
        XCTAssertGreaterThan(plain.count, 1440 * 1080 * 4 - 1)
        XCTAssertNotEqual(plain.max(), 0, "the drawn frame has a picture")
    }

    func testDrawnFramesShowTheLook() throws {
        let source = try pattern()
        var clean = Look()
        clean.aspect = .r4x3
        var crt = clean
        crt.retro = arcade().retro
        XCTAssertNotEqual(try draw(RenderConfig(look: crt), source: source), try draw(RenderConfig(look: clean), source: source))
    }
}

final class LookRecorderTests: XCTestCase {
    func testRecordingWithALookWritesTheDrawnFrameAndTheSound() async throws {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2))
        let look = try XCTUnwrap(RecordRenderer(config: RenderConfig(look: SavedLook.builtIn[4].look), bars: BarDetector()))
        let r = Recorder(audioFormat: format, codec: .hevc, look: look)

        var pixel: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true] as CFDictionary, &pixel)
        let buffer = try XCTUnwrap(pixel)
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1600))
        pcm.frameLength = 1600
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        for i in 0..<30 {
            let t = start + CMTime(value: CMTimeValue(i), timescale: 30)
            r.appendVideo(buffer, time: t)
            r.appendAudio(pcm, time: AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(t)))
            try await Task.sleep(for: .milliseconds(33))
        }
        let url = try await r.finish()
        defer { try? FileManager.default.removeItem(at: url) }

        let asset = AVURLAsset(url: url)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(video.count, 1)
        XCTAssertEqual(audio.count, 1)
        let videoTrack = try XCTUnwrap(video.first)
        let audioTrack = try XCTUnwrap(audio.first)
        let size = try await videoTrack.load(.naturalSize)
        XCTAssertEqual(size, CGSize(width: 1440, height: 1080), "Arcade CRT is 4:3, drawn at 1080 lines")
        let videoStart = try await videoTrack.load(.timeRange).start
        let audioStart = try await audioTrack.load(.timeRange).start
        XCTAssertEqual(audioStart.seconds, videoStart.seconds, accuracy: 1.0 / 30, "sound starts with the picture")
    }

    func testProResRecordingWritesProRes() async throws {
        guard RecordingCodec.available.contains(.proRes422) else { throw XCTSkip("No ProRes encoder on this device") }
        let r = Recorder(audioFormat: nil, codec: .proRes422)
        var pixel: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixel)
        let buffer = try XCTUnwrap(pixel)
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        for i in 0..<15 {
            r.appendVideo(buffer, time: start + CMTime(value: CMTimeValue(i), timescale: 30))
            try await Task.sleep(for: .milliseconds(33))
        }
        let url = try await r.finish()
        defer { try? FileManager.default.removeItem(at: url) }
        let tracks = try await AVURLAsset(url: url).loadTracks(withMediaType: .video)
        let descriptions = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
        let description = try XCTUnwrap(descriptions.first)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(description), kCMVideoCodecType_AppleProRes422)
    }
}
