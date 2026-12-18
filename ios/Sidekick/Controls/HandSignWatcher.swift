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
  /// Each hand's 21 joints in `HandSkeleton.joints` order, in Vision coordinates (0 to 1,
  /// y up), nil where Vision was unsure. For drawing the skeleton in "Try it"; never kept.
  var hands: [[CGPoint?]] = []
}

/// The bones of a hand, for drawing what Vision found. Pure, so it is unit tested.
enum HandSkeleton {
  /// Wrist, then thumb, index, middle, ring and little finger, each from base to tip.
  static let joints: [VNHumanHandPoseObservation.JointName] = [
    .wrist,
    .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
    .indexMCP, .indexPIP, .indexDIP, .indexTip,
    .middleMCP, .middlePIP, .middleDIP, .middleTip,
    .ringMCP, .ringPIP, .ringDIP, .ringTip,
    .littleMCP, .littlePIP, .littleDIP, .littleTip,
  ]

  /// Pairs of joint positions joined by a bone: each finger from the wrist to its tip.
  static let bones: [(Int, Int)] = {
    var pairs: [(Int, Int)] = []
    for finger in 0..<5 {
      let base = 1 + finger * 4
      pairs.append((0, base))
      for step in 0..<3 { pairs.append((base + step, base + step + 1)) }
    }
    // Across the palm, knuckle to knuckle.
    pairs += [(5, 9), (9, 13), (13, 17)]
    return pairs
  }()

  /// Where a Vision point lands in a view of `size` showing the frame with aspect fill.
  /// `aspect` is the frame's width over its height; `mirrored` for the front camera, whose
  /// preview is shown mirrored.
  static func place(_ point: CGPoint, in size: CGSize, aspect: CGFloat, mirrored: Bool) -> CGPoint {
    guard size.width > 0, size.height > 0, aspect > 0 else { return .zero }
    let x = mirrored ? 1 - point.x : point.x
    let y = 1 - point.y
    // Aspect fill: scale so the frame covers the view, centred, edges cut off.
    let viewAspect = size.width / size.height
    var drawn = size
    if aspect > viewAspect {
      drawn.width = size.height * aspect
    } else {
      drawn.height = size.width / aspect
    }
    let left = (size.width - drawn.width) / 2
    let top = (size.height - drawn.height) / 2
    return CGPoint(x: left + x * drawn.width, y: top + y * drawn.height)
  }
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
      reading.hands.append(
        HandSkeleton.joints.map { joint in
          guard let found = points[joint], found.confidence > 0.3 else { return nil }
          return found.location
        })
    }
    guard let first = hands.first else { return reading }
    reading.sign = HandSignClassifier.classify(hands)
    reading.confidence = confidences.min() ?? 0
    reading.fingertip = first.tips[1]
    reading.direction = HandSignClassifier.pointing(first)
    return reading
  }
}
