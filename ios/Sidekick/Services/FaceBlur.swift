import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Blurs faces on the phone before a photo is stored or uploaded (SPEC sections 3 and 6).
/// This only finds where faces are. It never works out whose they are.
enum FaceBlur {
  struct Result {
    let jpeg: Data
    let faces: Int
  }

  enum BlurError: LocalizedError {
    case unreadable
    case detectionFailed(String)

    var errorDescription: String? {
      switch self {
      case .unreadable: return "The photo could not be read."
      case .detectionFailed(let why): return "Couldn't check the photo for faces, so it was not sent. \(why)"
      }
    }
  }

  /// Longest side of the image that leaves the phone.
  static let maxSide: CGFloat = 2400

  /// Returns an upright JPEG with every detected face blurred. If detection itself fails
  /// the photo is not returned at all, so an unchecked image can never be uploaded.
  /// `maxSide` makes the result smaller than usual, for a quick look that uploads faster.
  static func process(_ data: Data, maxSide: Int? = nil) throws -> Result {
    guard let source = UIImage(data: data) else { throw BlurError.unreadable }
    let upright = normalized(source, maxSide: maxSide.map { min(CGFloat($0), Self.maxSide) } ?? Self.maxSide)
    guard let cg = upright.cgImage else { throw BlurError.unreadable }

    let request = VNDetectFaceRectanglesRequest()
    #if targetEnvironment(simulator)
    // CI simulators have no GPU or Neural Engine for Vision to use.
    request.usesCPUOnly = true
    #endif
    do {
      try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
    } catch {
      throw BlurError.detectionFailed(error.localizedDescription)
    }
    let faces = request.results ?? []
    let rects = faces.map { pixelRect(for: $0.boundingBox, width: cg.width, height: cg.height) }
    let output = rects.isEmpty ? upright : blurred(upright, rects: rects)
    guard let jpeg = output.jpegData(compressionQuality: 0.9) else { throw BlurError.unreadable }
    return Result(jpeg: jpeg, faces: rects.count)
  }

  /// Vision gives a box in 0...1 with the origin at the bottom left. This converts it to
  /// pixels with the origin at the top left, and grows it by 25% so hair and chin are covered.
  static func pixelRect(for box: CGRect, width: Int, height: Int) -> CGRect {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let rect = CGRect(
      x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
    return rect.insetBy(dx: -rect.width * 0.25, dy: -rect.height * 0.25)
      .intersection(CGRect(x: 0, y: 0, width: w, height: h))
  }

  /// Redraws the image upright and no larger than `maxSide`. Redrawing also drops EXIF.
  private static func normalized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
    let scale = min(1, maxSide / max(image.size.width, image.size.height))
    let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
  }

  private static func blurred(_ image: UIImage, rects: [CGRect]) -> UIImage {
    guard let cg = image.cgImage else { return image }
    let context = CIContext()
    let full = CIImage(cgImage: cg)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in
      image.draw(at: .zero)
      for rect in rects where rect.width > 1 && rect.height > 1 {
        // Core Image's origin is the bottom left, so flip the rectangle for the crop.
        let ciRect = CGRect(
          x: rect.minX, y: CGFloat(cg.height) - rect.maxY, width: rect.width, height: rect.height)
        let filter = CIFilter.gaussianBlur()
        filter.inputImage = full.clampedToExtent()
        filter.radius = Float(max(rect.width, rect.height) / 4)
        guard let out = filter.outputImage?.cropped(to: ciRect),
          let patch = context.createCGImage(out, from: ciRect)
        else {
          // If the blur can't be drawn, cover the face completely instead of leaving it.
          UIColor.black.setFill()
          UIRectFill(rect)
          continue
        }
        UIImage(cgImage: patch).draw(in: rect)
      }
    }
  }
}
