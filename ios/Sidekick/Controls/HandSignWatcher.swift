import CoreGraphics
import Foundation
import Vision

/// What one camera frame showed.
struct HandReading: Sendable {
  var sign: HandSign?
  /// How sure Apple Vision was of the hand's joints, 0 to 1. Zero when no hand was found.
  var confidence: Float = 0
  /// Tip of the index finger and the way it points, in Vision coordinates (0 to 1, y up).
  var fingertip: CGPoint?
  var direction: CGVector?
}

/// Looks for a hand sign in camera frames, using Apple Vision's hand pose on the phone.
///
/// It never starts a camera, and Sidekick never starts one for it. It is handed the frames of
/// a stream that is already running because a photo is being taken, so the glasses' capture
/// LED is on for the reason the wearer expects. Frames are examined in memory and dropped;
/// nothing is stored or uploaded, and a hand's shape identifies nobody. One sign counts per
/// stream, except in "camera on", which the wearer starts and where signs keep counting.
final class HandSignWatcher: @unchecked Sendable {
  /// A sign was held long enough. Called once per sign, on a background queue.
  private let onSign: @Sendable (HandSign, HandReading) -> Void
  /// Every frame that was examined, for the "Try it" screen.
  private let onReading: (@Sendable (HandReading) -> Void)?
  private let queue = DispatchQueue(label: "sidekick.handsigns", qos: .userInitiated)
  private let lock = NSLock()
  private var armed = false
  private var busy = false
  /// A sign has already counted in this stream.
  private var spent = false
  /// "Camera on": a sign can count again and again, with a short rest after each.
  private var repeats = false
  private var restUntil = Date.distantPast
  private let restSeconds = 1.5
  private var holdSeconds = 0.5
  private var lastRun = Date.distantPast
  private var hold = SignHold()

  /// At most this many frames a second are examined; the rest are skipped.
  private let framesPerSecond = 8.0

  init(
    onReading: (@Sendable (HandReading) -> Void)? = nil,
    onSign: @escaping @Sendable (HandSign, HandReading) -> Void
  ) {
    self.onReading = onReading
    self.onSign = onSign
  }

  /// Starts paying attention to frames. `holdSeconds` is how long a sign must be held.
  func arm(holdSeconds: Double, repeats: Bool = false) {
    lock.lock()
    armed = true
    spent = false
    self.repeats = repeats
    restUntil = Date.distantPast
    self.holdSeconds = holdSeconds
    hold = SignHold(seconds: holdSeconds)
    lock.unlock()
  }

  func disarm() {
    lock.lock()
    armed = false
    lock.unlock()
  }

  /// A camera stream has just started: forget anything half-seen in the one before.
  func streamBegan() {
    lock.lock()
    spent = false
    hold = SignHold(seconds: holdSeconds)
    lock.unlock()
  }

  /// Offer a frame. `make` is only called if this frame will be examined, so the caller does
  /// not convert frames that would be skipped.
  func consider(_ make: () -> CGImage?) {
    lock.lock()
    let now = Date()
    let skip =
      !armed || spent || busy || now < restUntil || now.timeIntervalSince(lastRun) < 1 / framesPerSecond
    if !skip {
      busy = true
      lastRun = now
    }
    lock.unlock()
    if skip { return }
    let image = make()
    queue.async { [self] in
      let reading = image.map(Self.read) ?? HandReading()
      lock.lock()
      busy = false
      let held = armed && !spent ? hold.add(reading.sign?.rawValue, at: now.timeIntervalSinceReferenceDate) : nil
      if held != nil {
        if repeats {
          restUntil = now.addingTimeInterval(restSeconds)
          hold = SignHold(seconds: holdSeconds)
        } else {
          spent = true
        }
      }
      lock.unlock()
      onReading?(reading)
      if let held, let sign = HandSign(rawValue: held) { onSign(sign, reading) }
    }
  }

  static func read(_ image: CGImage) -> HandReading {
    var reading = HandReading()
    let request = VNDetectHumanHandPoseRequest()
    request.maximumHandCount = 2
    try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    var hands: [HandSignClassifier.Hand] = []
    var confidences: [Float] = []
    for observation in request.results ?? [] {
      guard let points = try? observation.recognizedPoints(.all) else { continue }
      var lowest: Float = 1
      func point(_ joint: VNHumanHandPoseObservation.JointName) -> CGPoint? {
        guard let found = points[joint], found.confidence > 0.3 else { return nil }
        lowest = min(lowest, found.confidence)
        return found.location
      }
      let tipJoints: [VNHumanHandPoseObservation.JointName] = [.thumbTip, .indexTip, .middleTip, .ringTip, .littleTip]
      // The thumb is measured from its base joint, because its last segment is short.
      let middleJoints: [VNHumanHandPoseObservation.JointName] = [.thumbMP, .indexPIP, .middlePIP, .ringPIP, .littlePIP]
      let tips = tipJoints.compactMap { point($0) }
      let middles = middleJoints.compactMap { point($0) }
      guard let wrist = point(.wrist), let base = point(.indexMCP), tips.count == 5, middles.count == 5
      else { continue }
      hands.append(.init(wrist: wrist, tips: tips, middles: middles, indexBase: base))
      confidences.append(lowest)
    }
    guard let first = hands.first else { return reading }
    reading.sign = HandSignClassifier.classify(hands)
    reading.confidence = confidences.min() ?? 0
    reading.fingertip = first.tips[1]
    reading.direction = HandSignClassifier.pointing(first)
    return reading
  }
}
