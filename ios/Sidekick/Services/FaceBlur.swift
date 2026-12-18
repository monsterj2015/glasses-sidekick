import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Blurs faces on the phone before a photo is stored or uploaded (SPEC sections 3 and 6).
/// This only finds where faces are. It never works out whose they are.
///
/// Three passes, because one pass over the whole photo misses people:
/// 1. Faces in the whole photo.
/// 2. Faces in four overlapping quarters, where a small or distant face is 1.7 times larger
///    to the detector.
/// 3. People (head and shoulders). Where a person was found but no face on them, such as a
///    face in profile or turned away, the head area of that person is blurred instead.
///
/// What this still cannot catch, so a photo is never "guaranteed anonymous":
/// - faces only a few pixels across, far in the background;
/// - a face mostly hidden (behind a hand, a mask with a hat, a phone) on a person the people
///   pass also missed, for example someone cut off at the edge of the frame;
/// - strong motion blur or very low light;
/// - anything other than a face that can identify someone: a name badge, a tattoo, a number
///   plate, a jacket with a name on it, a voice.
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
    // A UI test run stops here if a caller put this on the main thread again: it held the
    // screen for 30 seconds in CI run 50248447495. On a phone nothing stops: a stall beats a crash.
    if Thread.isMainThread, ProcessInfo.processInfo.arguments.contains("--ui-testing") {
      fatalError("FaceBlur.process must not run on the main thread: use processOffMain")
    }
    guard let source = UIImage(data: data) else { throw BlurError.unreadable }
    let upright = normalized(source, maxSide: maxSide.map { min(CGFloat($0), Self.maxSide) } ?? Self.maxSide)
    guard let cg = upright.cgImage else { throw BlurError.unreadable }

    let rects = try areasToBlur(in: cg)
    let output = rects.isEmpty ? upright : blurred(upright, rects: rects)
    guard let jpeg = output.jpegData(compressionQuality: 0.9) else { throw BlurError.unreadable }
    return Result(jpeg: jpeg, faces: rects.count)
  }

  /// `process` on a background thread. Vision runs over the photo six times (the whole photo,
  /// four quarters, people), long enough to hold up the screen on the main thread: in CI one
  /// photo command kept the app's main thread busy for over 30 seconds (run 50248447495).
  static func processOffMain(_ data: Data, maxSide: Int? = nil) async throws -> Result {
    try await OffMain.attempt { try process(data, maxSide: maxSide) }
  }

  /// Every area to blur, in pixels with the origin at the top left. See the three passes above.
  /// If any pass fails the error is thrown, so a photo that was not fully checked is not sent.
  static func areasToBlur(in cg: CGImage) throws -> [CGRect] {
    let whole = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
    let first = try detect(cg, people: true)
    var rects = first.faces.map { pixelRect(for: $0, inTile: whole, width: cg.width, height: cg.height) }
    for tile in tiles(width: cg.width, height: cg.height) {
      guard let piece = cg.cropping(to: tile) else { continue }
      let found = try detect(piece, people: false)
      rects += found.faces.map { pixelRect(for: $0, inTile: tile, width: cg.width, height: cg.height) }
    }
    for person in first.people {
      let body = CGRect(
        x: person.minX * whole.width, y: (1 - person.maxY) * whole.height,
        width: person.width * whole.width, height: person.height * whole.height)
      let head = headRect(forUpperBody: body).intersection(whole)
      // A face already found on this person is blurred by its own, tighter box.
      let faceFound = rects.contains { head.contains(CGPoint(x: $0.midX, y: $0.midY)) }
      if !faceFound { rects.append(head) }
    }
    return merged(rects)
  }

  /// One Vision run over an image: face boxes and, if asked, head-and-shoulders boxes of
  /// people. Boxes are in 0...1 with the origin at the bottom left.
  private static func detect(_ cg: CGImage, people: Bool) throws -> (faces: [CGRect], people: [CGRect]) {
    let faceRequest = VNDetectFaceRectanglesRequest()
    let peopleRequest = VNDetectHumanRectanglesRequest()
    peopleRequest.upperBodyOnly = true
    #if targetEnvironment(simulator)
    // CI simulators have no GPU or Neural Engine for Vision to use.
    faceRequest.usesCPUOnly = true
    peopleRequest.usesCPUOnly = true
    #endif
    var requests: [VNRequest] = [faceRequest]
    if people { requests.append(peopleRequest) }
    do {
      try VNImageRequestHandler(cgImage: cg, options: [:]).perform(requests)
    } catch {
      throw BlurError.detectionFailed(error.localizedDescription)
    }
    let faceBoxes = (faceRequest.results ?? []).map { $0.boundingBox }
    let peopleBoxes = people ? (peopleRequest.results ?? []).map { $0.boundingBox } : []
    return (faceBoxes, peopleBoxes)
  }

  /// Photos smaller than this on their short side are not cut into quarters.
  static let minTiledSide = 600

  /// Four overlapping quarters of the photo, each 60% of its width and height, so the middle
  /// fifth is covered by all of them. Empty for a small photo.
  static func tiles(width: Int, height: Int) -> [CGRect] {
    guard min(width, height) >= minTiledSide else { return [] }
    let w = CGFloat(width)
    let h = CGFloat(height)
    let tw = (w * 0.6).rounded()
    let th = (h * 0.6).rounded()
    return [
      CGRect(x: 0, y: 0, width: tw, height: th),
      CGRect(x: w - tw, y: 0, width: tw, height: th),
      CGRect(x: 0, y: h - th, width: tw, height: th),
      CGRect(x: w - tw, y: h - th, width: tw, height: th),
    ]
  }

  /// Where the head is likely to be inside a head-and-shoulders box (pixels, origin top left):
  /// the top half, and the middle 70% of the width. Generous on purpose.
  static func headRect(forUpperBody body: CGRect) -> CGRect {
    CGRect(
      x: body.minX + body.width * 0.15, y: body.minY, width: body.width * 0.7,
      height: body.height * 0.5)
  }

  /// Joins boxes that cover the same face (found in the whole photo and again in a quarter),
  /// so each is blurred once. A box whose centre lies inside a larger one is merged into it.
  static func merged(_ rects: [CGRect]) -> [CGRect] {
    var out: [CGRect] = []
    let bySize = rects.sorted { $0.width * $0.height > $1.width * $1.height }
    for rect in bySize where rect.width > 1 && rect.height > 1 {
      let centre = CGPoint(x: rect.midX, y: rect.midY)
      if let i = out.firstIndex(where: { $0.contains(centre) }) {
        out[i] = out[i].union(rect)
      } else {
        out.append(rect)
      }
    }
    return out
  }

  /// Vision gives a box in 0...1 with the origin at the bottom left. This converts it to
  /// pixels with the origin at the top left, and grows it by 25% so hair and chin are covered.
  static func pixelRect(for box: CGRect, width: Int, height: Int) -> CGRect {
    pixelRect(
      for: box, inTile: CGRect(x: 0, y: 0, width: width, height: height), width: width,
      height: height)
  }

  /// The same for a box found inside one piece (`tile`) of a photo `width` by `height`.
  static func pixelRect(for box: CGRect, inTile tile: CGRect, width: Int, height: Int) -> CGRect {
    let rect = CGRect(
      x: tile.minX + box.minX * tile.width, y: tile.minY + (1 - box.maxY) * tile.height,
      width: box.width * tile.width, height: box.height * tile.height)
    return rect.insetBy(dx: -rect.width * 0.25, dy: -rect.height * 0.25)
      .intersection(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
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

/// Runs work that blocks (Vision, drawing a photo) on a background thread and hands back the
/// result, so the screen stays free meanwhile.
enum OffMain {
  static func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await Task.detached(priority: .userInitiated) { work() }.value
  }

  /// The same for work that can fail.
  static func attempt<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached(priority: .userInitiated) { try work() }.value
  }
}
