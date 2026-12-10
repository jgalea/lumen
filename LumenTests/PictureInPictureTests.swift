import CoreMedia
import CoreVideo
import XCTest
@testable import Lumen

final class PictureInPictureTests: XCTestCase {
    private func pixelBuffer(width: Int = 1920, height: Int = 1080, format: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary
        CVPixelBufferCreate(nil, width, height, format, attrs, &buffer)
        return try XCTUnwrap(buffer)
    }

    func testFrameIsWrappedWithoutCopyingAndShownImmediately() throws {
        let buffer = try pixelBuffer()
        let time = CMTime(value: 123_456, timescale: 1_000_000_000)
        var format: CMVideoFormatDescription?
        let sample = try XCTUnwrap(SampleBufferFeeder.sampleBuffer(buffer, time: time, format: &format))

        XCTAssertTrue(CMSampleBufferGetImageBuffer(sample) === buffer)
        XCTAssertEqual(CMSampleBufferGetPresentationTimeStamp(sample), time)
        XCTAssertTrue(CMSampleBufferIsValid(sample))
        let attachments = try XCTUnwrap(CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]])
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments[0][kCMSampleAttachmentKey_DisplayImmediately] as? Bool, true)

        let described = try XCTUnwrap(format)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(described), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(described).width, 1920)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(described).height, 1080)
    }

    func testFormatIsReusedUntilTheFrameChanges() throws {
        var format: CMVideoFormatDescription?
        _ = try XCTUnwrap(SampleBufferFeeder.sampleBuffer(try pixelBuffer(), time: .zero, format: &format))
        let first = try XCTUnwrap(format)

        _ = try XCTUnwrap(SampleBufferFeeder.sampleBuffer(try pixelBuffer(), time: .zero, format: &format))
        XCTAssertTrue(format === first)

        let smaller = try pixelBuffer(width: 1280, height: 720)
        let sample = try XCTUnwrap(SampleBufferFeeder.sampleBuffer(smaller, time: .zero, format: &format))
        XCTAssertFalse(format === first)
        XCTAssertEqual(CMVideoFormatDescriptionGetDimensions(try XCTUnwrap(format)).width, 1280)
        XCTAssertTrue(CMSampleBufferGetFormatDescription(sample) === format)

        let rgb = try pixelBuffer(width: 1280, height: 720, format: kCVPixelFormatType_32BGRA)
        _ = try XCTUnwrap(SampleBufferFeeder.sampleBuffer(rgb, time: .zero, format: &format))
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(format)), kCVPixelFormatType_32BGRA)
    }
}
