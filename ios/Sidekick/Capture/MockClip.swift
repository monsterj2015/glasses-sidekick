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
  /// The whole clip, not one frame: a busy simulator's software encoder can stay full for
  /// seconds at a time (the old 10 s per-frame poll ran out in run 50501701600).
  static let timeLimit: TimeInterval = 90

  static func make(from image: UIImage, at url: URL) async throws {
    // A clip left by an earlier run, or none: either way the writer needs the name free.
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
    let sink = WriterSink(input: input, adaptor: adaptor, frame: frame, frameRate: frameRate)
    do {
      try await FramePump.run(sink, frames: seconds * Int(frameRate), timeLimit: timeLimit)
    } catch {
      writer.cancelWriting()
      throw CaptureError.failed("\(error.localizedDescription) \(writer.error?.localizedDescription ?? "")")
    }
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

/// Where the pump puts frames: an `AVAssetWriterInput` in the app, a fake in the tests.
protocol FrameSink: AnyObject, Sendable {
  var isReadyForMoreMediaData: Bool { get }
  func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void)
  func append(frame index: Int) -> Bool
  func markAsFinished()
}

/// Writes frames as fast as the input takes them, woken by the input's own "ready" signal
/// instead of a poll, with one time limit for the whole clip.
/// https://developer.apple.com/documentation/avfoundation/avassetwriterinput/requestmediadatawhenready(on:using:)
enum FramePump {
  enum Failure: LocalizedError {
    case stalled(written: Int, of: Int)
    case appendFailed(at: Int)

    var errorDescription: String? {
      switch self {
      case .stalled(let written, let total):
        return "The mock video writer stalled after \(written) of \(total) frames."
      case .appendFailed(let index): return "Couldn't write frame \(index) of the mock video."
      }
    }
  }

  static func run(_ sink: FrameSink, frames: Int, timeLimit: TimeInterval) async throws {
    let queue = DispatchQueue(label: "sidekick.mockclip")
    let state = PumpState()
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      state.continuation = continuation
      sink.requestMediaDataWhenReady(on: queue) {
        guard !state.done else { return }
        while sink.isReadyForMoreMediaData && state.next < frames {
          guard sink.append(frame: state.next) else {
            state.finish(.failure(Failure.appendFailed(at: state.next)))
            return
          }
          state.next += 1
        }
        if state.next == frames {
          sink.markAsFinished()
          state.finish(.success(()))
        }
      }
      queue.asyncAfter(deadline: .now() + timeLimit) {
        state.finish(.failure(Failure.stalled(written: state.next, of: frames)))
      }
    }
  }
}

/// The pump's progress. Unchecked: it is only read and written on the pump's serial queue.
private final class PumpState: @unchecked Sendable {
  var next = 0
  var done = false
  var continuation: CheckedContinuation<Void, Error>?

  func finish(_ result: Result<Void, Error>) {
    guard !done else { return }
    done = true
    continuation?.resume(with: result)
    continuation = nil
  }
}

/// The real sink. Unchecked: AVFoundation calls it on the pump's queue only.
private final class WriterSink: FrameSink, @unchecked Sendable {
  let input: AVAssetWriterInput
  let adaptor: AVAssetWriterInputPixelBufferAdaptor
  let frame: CVPixelBuffer
  let frameRate: Int32

  init(input: AVAssetWriterInput, adaptor: AVAssetWriterInputPixelBufferAdaptor, frame: CVPixelBuffer, frameRate: Int32) {
    self.input = input
    self.adaptor = adaptor
    self.frame = frame
    self.frameRate = frameRate
  }

  var isReadyForMoreMediaData: Bool { input.isReadyForMoreMediaData }

  func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) {
    input.requestMediaDataWhenReady(on: queue) { block() }
  }

  func append(frame index: Int) -> Bool {
    adaptor.append(frame, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: frameRate))
  }

  func markAsFinished() { input.markAsFinished() }
}
