import CoreImage
import CoreVideo
import Photos
import UIKit

enum Snapshot {
    enum Failure: Error {
        case noFrame
        case denied
    }

    private static let context = CIContext()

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
}
