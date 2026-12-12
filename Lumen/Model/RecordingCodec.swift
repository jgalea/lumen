import AVFoundation
import VideoToolbox

/// How recordings are compressed. HEVC everywhere; ProRes where this device has an encoder for it.
enum RecordingCodec: String, CaseIterable, Codable, Identifiable {
    case hevc, proRes422Proxy, proRes422, proRes422HQ

    var id: String { rawValue }

    var label: String {
        switch self {
        case .hevc: "HEVC"
        case .proRes422Proxy: "ProRes 422 Proxy"
        case .proRes422: "ProRes 422"
        case .proRes422HQ: "ProRes 422 HQ"
        }
    }

    var videoCodec: AVVideoCodecType {
        switch self {
        case .hevc: .hevc
        case .proRes422Proxy: .proRes422Proxy
        case .proRes422: .proRes422
        case .proRes422HQ: .proRes422HQ
        }
    }

    var codecType: CMVideoCodecType {
        switch self {
        case .hevc: kCMVideoCodecType_HEVC
        case .proRes422Proxy: kCMVideoCodecType_AppleProRes422Proxy
        case .proRes422: kCMVideoCodecType_AppleProRes422
        case .proRes422HQ: kCMVideoCodecType_AppleProRes422HQ
        }
    }

    /// Bits per pixel per frame. ProRes comes from Apple's target data rates for 1080p at 29.97 fps (45, 147 and
    /// 220 Mbps) and holds close to them. HEVC is a typical rate for game footage and moves with the picture.
    var bitsPerPixel: Double {
        switch self {
        case .hevc: 0.12
        case .proRes422Proxy: 0.724
        case .proRes422: 2.366
        case .proRes422HQ: 3.54
        }
    }

    func bytesPerMinute(width: Int, height: Int, fps: Double) -> Double {
        bitsPerPixel * Double(width * height) * fps * 60 / 8
    }

    /// "1.1 GB a minute", rounded the way the Finder shows sizes.
    func storageText(width: Int, height: Int, fps: Double) -> String {
        let bytes = Int64(bytesPerMinute(width: width, height: height, fps: fps).rounded())
        return "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) a minute"
    }

    /// The codecs to offer, given the encoders this device has. HEVC is always there.
    static func offered(encoders: Set<CMVideoCodecType>) -> [RecordingCodec] {
        allCases.filter { $0 == .hevc || encoders.contains($0.codecType) }
    }

    static let available: [RecordingCodec] = offered(encoders: installedEncoders())

    /// The saved choice, or HEVC when it isn't one this device can write.
    func resolved(in available: [RecordingCodec] = RecordingCodec.available) -> RecordingCodec {
        available.contains(self) ? self : .hevc
    }

    /// Encoders VideoToolbox has that the asset writer also takes for a movie.
    private static func installedEncoders() -> Set<CMVideoCodecType> {
        var list: CFArray?
        guard VTCopyVideoEncoderList(nil, &list) == noErr, let entries = list as? [[String: Any]] else { return [] }
        let listed = Set(entries.compactMap { ($0[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value })
        let probe = FileManager.default.temporaryDirectory.appendingPathComponent("codec-probe-\(UUID().uuidString).mov")
        guard let writer = try? AVAssetWriter(outputURL: probe, fileType: .mov) else { return [] }
        return listed.filter { type in
            guard let codec = allCases.first(where: { $0.codecType == type }) else { return false }
            return writer.canApply(outputSettings: [AVVideoCodecKey: codec.videoCodec, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080],
                                   forMediaType: .video)
        }
    }
}
