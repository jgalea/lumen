import CoreImage
import CoreVideo
#if canImport(UIKit)
import Photos
import UIKit
#else
import ImageIO
import UniformTypeIdentifiers
#endif

enum Snapshot {
    enum Failure: Error {
        case noFrame
        case denied
    }

    private static let context = CIContext()

    #if canImport(UIKit)
    static let destination = "Photos"

    static func image(from buffer: CVPixelBuffer) -> UIImage? {
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let cg = context.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func save(_ buffer: CVPixelBuffer?) async throws {
        guard let buffer, let image = image(from: buffer), let data = image.pngData() else { throw Failure.noFrame }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
        }
    }
    #else
    static let destination = "Pictures"

    /// Writes a PNG to the Lumen folder in Pictures, the way the Mac's own screenshots land in a folder.
    static func save(_ buffer: CVPixelBuffer?) async throws {
        guard let buffer else { throw Failure.noFrame }
        let ci = CIImage(cvPixelBuffer: buffer)
        guard let cg = context.createCGImage(ci, from: ci.extent) else { throw Failure.noFrame }
        let url: URL
        do {
            url = try LibraryFolder.newFile(in: .picturesDirectory, extension: "png")
        } catch {
            throw Failure.denied
        }
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw Failure.denied }
        CGImageDestinationAddImage(out, cg, nil)
        guard CGImageDestinationFinalize(out) else { throw Failure.denied }
    }
    #endif
}

#if os(macOS)
/// The Lumen folders in Pictures and Movies, where the Mac app saves screenshots and recordings.
enum LibraryFolder {
    static func newFile(in directory: FileManager.SearchPathDirectory, extension ext: String, date: Date = Date()) throws -> URL {
        let base = try FileManager.default.url(for: directory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = base.appending(path: "Lumen", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "Lumen \(stamp.string(from: date))"
        var url = folder.appending(path: "\(name).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(name) \(n).\(ext)")
            n += 1
        }
        return url
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }()
}
#endif
