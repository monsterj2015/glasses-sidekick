import AVFoundation
import UIKit

/// Makes a short HEVC clip that shows one still picture.
///
/// MockDeviceKit needs a video feed before it will stream. With the phone's camera as the feed,
/// a captured photo is a live camera frame, not the picture given to `setCapturedImage`. With a
/// video file as the feed, the captured photo is that picture. So the mock gets this clip.
enum MockClip {
  static let size = CGSize(width: 360, height: 640)
  static let seconds = 10
  static let frameRate: Int32 = 24

  static func make(from image: UIImage, at url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    guard let frame = pixelBuffer(showing: image) else {
      throw CaptureError.failed("Couldn't draw the mock video frame.")
    }
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc,
        AVVideoWidthKey: Int(size.width),
        AVVideoHeightKey: Int(size.height),
      ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input, sourcePixelBufferAttributes: nil)
    guard writer.canAdd(input) else { throw CaptureError.failed("This device can't write HEVC video.") }
    writer.add(input)
    guard writer.startWriting() else {
      throw CaptureError.failed("Couldn't start the mock video. \(writer.error?.localizedDescription ?? "")")
    }
    writer.startSession(atSourceTime: .zero)
    for index in 0..<(seconds * Int(frameRate)) {
      var waited = 0
      while !input.isReadyForMoreMediaData {
        try await Task.sleep(nanoseconds: 5_000_000)
        waited += 1
        if waited > 2000 { throw CaptureError.failed("The mock video writer stalled.") }
      }
      let time = CMTime(value: CMTimeValue(index), timescale: frameRate)
      guard adaptor.append(frame, withPresentationTime: time) else {
        throw CaptureError.failed("Couldn't write the mock video. \(writer.error?.localizedDescription ?? "")")
      }
    }
    input.markAsFinished()
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw CaptureError.failed("Couldn't finish the mock video. \(writer.error?.localizedDescription ?? "")")
    }
  }

  /// The picture, fitted inside a white portrait frame.
  private static func pixelBuffer(showing image: UIImage) -> CVPixelBuffer? {
    guard let cgImage = image.cgImage else { return nil }
    let width = Int(size.width)
    let height = Int(size.height)
    let attributes: [CFString: Any] = [
      kCVPixelBufferCGImageCompatibilityKey: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any],
    ]
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(
      kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
    guard let buffer else { return nil }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(buffer),
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    context.setFillColor(UIColor.white.cgColor)
    context.fill(CGRect(origin: .zero, size: size))
    let scale = min(size.width / CGFloat(cgImage.width), size.height / CGFloat(cgImage.height))
    let drawn = CGSize(width: CGFloat(cgImage.width) * scale, height: CGFloat(cgImage.height) * scale)
    context.draw(
      cgImage,
      in: CGRect(
        x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
        width: drawn.width, height: drawn.height))
    return buffer
  }
}
