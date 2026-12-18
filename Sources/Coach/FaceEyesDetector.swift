import CoreGraphics
import Foundation
import Vision

/// Finds faces and their eye outlines with Apple's Vision framework, for the
/// eye check (`EyeCheck` turns them into open or closed). The request's
/// revision is pinned, so a macOS update can't quietly change the landmarks
/// the thresholds were set on.
public enum FaceEyesDetector {
    /// The 76-point landmarks, with each face's yaw. macOS 12 and later.
    public static let revision = VNDetectFaceLandmarksRequestRevision3

    /// Faces in the picture, largest first. Empty when there are none or
    /// Vision couldn't run.
    public static func detect(_ image: CGImage) -> [FaceEyes] {
        let request = VNDetectFaceLandmarksRequest()
        request.revision = revision
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil, let results = request.results else { return [] }
        let size = CGSize(width: image.width, height: image.height)
        func points(_ region: VNFaceLandmarkRegion2D?) -> [EyePoint] {
            (region?.pointsInImage(imageSize: size) ?? []).map { EyePoint(Double($0.x), Double($0.y)) }
        }
        return results.map { face in
            FaceEyes(faceWidth: Double(face.boundingBox.width * size.width),
                     yaw: face.yaw?.doubleValue,
                     leftEye: points(face.landmarks?.leftEye),
                     rightEye: points(face.landmarks?.rightEye))
        }
        .sorted { $0.faceWidth > $1.faceWidth }
    }
}
