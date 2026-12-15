import Foundation
import MWDATCamera
import UIKit
import Vision

/// Looks for a hand sign in video frames from the glasses, using Apple Vision's hand pose on the
/// phone. It never starts the camera: it is only handed frames from a stream that is already
/// running for another reason. Frames are examined in memory and dropped; nothing is stored or
/// uploaded, and a hand's shape identifies nobody.
final class HandSignWatcher: @unchecked Sendable {
  private let onSign: @Sendable (HandSign) -> Void
  private let queue = DispatchQueue(label: "sidekick.handsigns", qos: .utility)
  private let lock = NSLock()
  private var busy = false
  private var lastRun = Date.distantPast
  private var debouncer = HandSignDebouncer()

  /// At most this many frames a second are examined; the rest are skipped.
  private let framesPerSecond = 4.0

  init(onSign: @escaping @Sendable (HandSign) -> Void) {
    self.onSign = onSign
  }

  func consider(_ frame: VideoFrame) {
    lock.lock()
    let now = Date()
    let skip = busy || now.timeIntervalSince(lastRun) < 1 / framesPerSecond
    if !skip {
      busy = true
      lastRun = now
    }
    lock.unlock()
    if skip { return }
    let image = frame.makeUIImage()?.cgImage
    queue.async { [self] in
      let sign = image.flatMap(Self.detect)
      lock.lock()
      busy = false
      let settled = debouncer.add(sign)
      lock.unlock()
      if let settled { onSign(settled) }
    }
  }

  static func detect(_ image: CGImage) -> HandSign? {
    let request = VNDetectHumanHandPoseRequest()
    request.maximumHandCount = 1
    try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    guard let hand = request.results?.first, let points = try? hand.recognizedPoints(.all) else { return nil }

    func point(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
      guard let found = points[joint], found.confidence > 0.4 else { return nil }
      return found.location
    }
    let tipJoints: [VNHumanHandPoseObservation.JointName] = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]
    let tips = tipJoints.compactMap(point)
    // The thumb is measured from its base joint, because its last segment is short.
    let middleJoints: [VNHumanHandPoseObservation.JointName] = [.thumbMP, .indexPIP, .middlePIP, .ringPIP, .littlePIP]
    let middles = middleJoints.compactMap(point)
    guard let wrist = point(.wrist), tips.count == 5, middles.count == 5 else { return nil }
    return HandSignClassifier.classify(.init(wrist: wrist, tips: tips, middles: middles))
  }
}
