import CoreGraphics
import Foundation

// Silent controls: ways to drive Sidekick without speaking (SPEC section 3).
// This file is plain Swift with no glasses SDK in it, so all of it runs in unit tests.

/// Something the wearer does without speaking.
enum SilentGesture: String, CaseIterable, Codable, Identifiable {
  case captureShort, captureDouble, captureHold
  case touchTap, touchDoubleTap
  case swipeUp, swipeDown, swipeLeft, swipeRight
  case actionButton
  case nod, shake
  case thumbsUp, openPalm

  enum Group: String, CaseIterable {
    case buttons = "Capture button"
    case touchpad = "Touchpad"
    case head = "Head"
    case hands = "Hand signs"
  }

  var id: String { rawValue }

  var title: String {
    switch self {
    case .captureShort: return "Short press"
    case .captureDouble: return "Double press"
    case .captureHold: return "Press and hold"
    case .touchTap: return "Single tap"
    case .touchDoubleTap: return "Double tap"
    case .swipeUp: return "Swipe (up)"
    case .swipeDown: return "Swipe (down)"
    case .swipeLeft: return "Swipe (left)"
    case .swipeRight: return "Swipe (right)"
    case .actionButton: return "Action button"
    case .nod: return "Nod"
    case .shake: return "Head shake"
    case .thumbsUp: return "Thumbs up"
    case .openPalm: return "Open palm"
    }
  }

  var group: Group {
    switch self {
    case .captureShort, .captureDouble, .captureHold, .actionButton: return .buttons
    case .touchTap, .touchDoubleTap, .swipeUp, .swipeDown, .swipeLeft, .swipeRight: return .touchpad
    case .nod, .shake: return .head
    case .thumbsUp, .openPalm: return .hands
    }
  }
}

/// What Sidekick does in response.
enum SilentAction: String, CaseIterable, Codable, Identifiable {
  case none, snapAndAsk, saveThat, pauseResume, stopTalking, yes, no, volumeUp, volumeDown, repeatLast

  var id: String { rawValue }

  var title: String {
    switch self {
    case .none: return "Nothing"
    case .snapAndAsk: return "Take a photo and ask"
    case .saveThat: return "Save that"
    case .pauseResume: return "Pause or resume listening"
    case .stopTalking: return "Stop talking"
    case .yes: return "Yes"
    case .no: return "No / cancel"
    case .volumeUp: return "Speech louder"
    case .volumeDown: return "Speech quieter"
    case .repeatLast: return "Say the last reply again"
    }
  }
}

/// Which gesture does what. Editable in Settings and kept on the phone.
struct SilentMapping: Codable, Equatable {
  private var actions: [String: SilentAction]

  static let storageKey = "silentMapping"

  static let defaults = SilentMapping(actions: [
    SilentGesture.captureShort.rawValue: .snapAndAsk,
    SilentGesture.captureDouble.rawValue: .saveThat,
    SilentGesture.captureHold.rawValue: .pauseResume,
    // The glasses keep a single tap for themselves: it pauses the DAT session and the app is
    // never sent the tap. Sidekick can only react to the pause, which it does by going quiet.
    SilentGesture.touchTap.rawValue: .stopTalking,
    SilentGesture.touchDoubleTap.rawValue: .stopTalking,
    SilentGesture.swipeUp.rawValue: .volumeUp,
    SilentGesture.swipeDown.rawValue: .volumeDown,
    SilentGesture.swipeLeft.rawValue: .none,
    SilentGesture.swipeRight.rawValue: .repeatLast,
    SilentGesture.actionButton.rawValue: .none,
    SilentGesture.nod.rawValue: .yes,
    SilentGesture.shake.rawValue: .no,
    SilentGesture.thumbsUp.rawValue: .yes,
    SilentGesture.openPalm.rawValue: .stopTalking,
  ])

  subscript(gesture: SilentGesture) -> SilentAction {
    get { actions[gesture.rawValue] ?? Self.defaults.actions[gesture.rawValue] ?? .none }
    set { actions[gesture.rawValue] = newValue }
  }

  static func load(from store: UserDefaults = .standard) -> SilentMapping {
    guard let data = store.data(forKey: storageKey),
      let saved = try? JSONDecoder().decode(SilentMapping.self, from: data)
    else { return defaults }
    return saved
  }

  func save(to store: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(self) { store.set(data, forKey: Self.storageKey) }
  }
}

/// The experimental features, each behind its own switch. All are off until turned on, and with
/// all of them off the app works as before: push-to-talk and the chosen camera.
struct FeatureFlags: Equatable {
  /// DAT Inputs: capture button and touchpad events.
  var inputs = false
  /// DAT Motion: nod and head shake from the glasses' gyroscope.
  var headGestures = false
  /// Hand signs read from camera frames, only while a stream is already running.
  var handSigns = false

  static func load(from store: UserDefaults = .standard, launch: String? = nil) -> FeatureFlags {
    // UI tests pass the flags at launch, for example "inputs,headGestures".
    if let launch {
      let on = Set(launch.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
      return FeatureFlags(
        inputs: on.contains("inputs"), headGestures: on.contains("headGestures"),
        handSigns: on.contains("handSigns"))
    }
    return FeatureFlags(
      inputs: store.bool(forKey: "flag.inputs"), headGestures: store.bool(forKey: "flag.headGestures"),
      handSigns: store.bool(forKey: "flag.handSigns"))
  }

  func save(to store: UserDefaults = .standard) {
    store.set(inputs, forKey: "flag.inputs")
    store.set(headGestures, forKey: "flag.headGestures")
    store.set(handSigns, forKey: "flag.handSigns")
  }

  var anyOn: Bool { inputs || headGestures || handSigns }
}

/// Sorts out capture-button presses.
///
/// Known issue in DAT 1.1: a double press arrives as a short press followed by a double press.
/// Meta's workaround is to hold each short press briefly and drop it if a double press follows.
/// https://wearables.developer.meta.com/docs/develop/dat/knownissues
struct PressResolver {
  enum Press { case short, double, hold }

  /// How long a short press waits for a double press to follow, in milliseconds.
  var window: Int64 = 450
  private(set) var pendingShortAt: Int64?

  /// A press arrived at `ms`. Returns the gesture to act on now, if any.
  mutating func press(_ press: Press, at ms: Int64) -> SilentGesture? {
    switch press {
    case .short:
      pendingShortAt = ms
      return nil
    case .double:
      pendingShortAt = nil
      return .captureDouble
    case .hold:
      pendingShortAt = nil
      return .captureHold
    }
  }

  /// Call once the window has passed. Returns the short press if nothing replaced it.
  mutating func due(at ms: Int64) -> SilentGesture? {
    guard let started = pendingShortAt, ms - started >= window else { return nil }
    pendingShortAt = nil
    return .captureShort
  }
}

enum HeadGesture: Equatable { case nod, shake }

enum GyroAxis: String, CaseIterable, Codable, Identifiable {
  case x, y, z
  var id: String { rawValue }
}

/// Spots a nod or a head shake in gyroscope readings.
///
/// A nod is the head turning quickly one way and back, at least three swings in a row, about one
/// axis; a shake is the same about another. Walking and looking around do not reverse fast enough
/// or strongly enough to count. Which axis is which is a setting, because DAT 1.1 reports motion
/// rotated by 90 degrees on glasses without a display (Meta's known issues page).
struct HeadGestureDetector {
  var nodAxis: GyroAxis = .x
  var shakeAxis: GyroAxis = .y
  /// Turn rate a swing must reach, in radians per second.
  var threshold: Float = 1.2
  /// All swings of one gesture must fit in this many seconds.
  var window: Double = 1.6
  var swingsNeeded = 3
  /// Quiet time after a gesture, so one nod is not counted twice.
  var cooldown: Double = 1.5

  private var swings: [GyroAxis: [(time: Double, positive: Bool)]] = [:]
  private var quietUntil: Double = 0

  init(nodAxis: GyroAxis = .x, shakeAxis: GyroAxis = .y) {
    self.nodAxis = nodAxis
    self.shakeAxis = shakeAxis
  }

  mutating func reset() {
    swings = [:]
    quietUntil = 0
  }

  /// Feed one reading. `timestampNs` is the glasses' own clock.
  mutating func add(timestampNs: Int64, x: Float, y: Float, z: Float) -> HeadGesture? {
    let time = Double(timestampNs) / 1_000_000_000
    guard time >= quietUntil else { return nil }
    for (axis, value) in [(GyroAxis.x, x), (.y, y), (.z, z)] {
      var list = (swings[axis] ?? []).filter { time - $0.time <= window }
      if abs(value) >= threshold {
        let positive = value > 0
        if list.last?.positive != positive { list.append((time, positive)) }
      }
      swings[axis] = list
    }
    let nods = swings[nodAxis]?.count ?? 0
    let shakes = swings[shakeAxis]?.count ?? 0
    var found: HeadGesture?
    // The other axis must be nearly still, or it is just the head moving about.
    if nods >= swingsNeeded, shakes < 2 { found = .nod }
    if shakes >= swingsNeeded, nods < 2 { found = .shake }
    if found != nil {
      swings = [:]
      quietUntil = time + cooldown
    }
    return found
  }

  /// The axis with the most movement in a recording. Used to learn which axis a nod is on.
  static func busiestAxis(_ readings: [(x: Float, y: Float, z: Float)]) -> GyroAxis? {
    guard readings.count >= 5 else { return nil }
    let energy: [(GyroAxis, Float)] = [
      (.x, readings.reduce(0) { $0 + $1.x * $1.x }),
      (.y, readings.reduce(0) { $0 + $1.y * $1.y }),
      (.z, readings.reduce(0) { $0 + $1.z * $1.z }),
    ]
    guard let best = energy.max(by: { $0.1 < $1.1 }), best.1 / Float(readings.count) > 0.25 else {
      return nil
    }
    return best.0
  }

  /// Made-up readings of a gesture, for tests and for trying the feature on mock glasses.
  static func sample(
    _ gesture: HeadGesture, nodAxis: GyroAxis = .x, shakeAxis: GyroAxis = .y, startNs: Int64 = 0,
    hz: Double = 30, seconds: Double = 1.2, peak: Float = 2.5
  ) -> [(timestampNs: Int64, x: Float, y: Float, z: Float)] {
    let axis = gesture == .nod ? nodAxis : shakeAxis
    return (0..<Int(hz * seconds)).map { index in
      let t = Double(index) / hz
      // Two full back-and-forth movements a second.
      let value = peak * Float(sin(2 * Double.pi * 2 * t))
      return (
        startNs + Int64(t * 1_000_000_000), axis == .x ? value : 0, axis == .y ? value : 0,
        axis == .z ? value : 0
      )
    }
  }
}

enum HandSign: String, Equatable { case thumbsUp, openPalm }

/// Names a hand sign from the positions of the hand's joints.
///
/// Points are in Apple Vision's image coordinates: 0 to 1, with y growing upwards. Only the shape
/// of the hand is used. Nothing here identifies a person.
enum HandSignClassifier {
  struct Hand {
    var wrist: CGPoint
    /// Tip and middle joint of thumb, index, middle, ring and little finger, in that order.
    var tips: [CGPoint]
    var middles: [CGPoint]
  }

  private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
    hypot(a.x - b.x, a.y - b.y)
  }

  /// A finger is straight when its tip is clearly further from the wrist than its middle joint.
  static func extended(_ hand: Hand) -> [Bool] {
    zip(hand.tips, hand.middles).map { tip, middle in
      distance(tip, hand.wrist) > distance(middle, hand.wrist) * 1.2
    }
  }

  static func classify(_ hand: Hand) -> HandSign? {
    guard hand.tips.count == 5, hand.middles.count == 5 else { return nil }
    let straight = extended(hand)
    let fingers = straight.dropFirst()
    if straight[0], fingers.allSatisfy({ $0 }) { return .openPalm }
    // Thumb straight and pointing up, the other four curled in.
    let size = distance(hand.middles[2], hand.wrist)
    if straight[0], fingers.allSatisfy({ !$0 }), hand.tips[0].y - hand.wrist.y > size * 0.6 {
      return .thumbsUp
    }
    return nil
  }
}

/// A sign only counts once it has been seen in several frames in a row.
struct HandSignDebouncer {
  var framesNeeded = 3
  private var last: HandSign?
  private var count = 0
  private var reported: HandSign?

  mutating func add(_ sign: HandSign?) -> HandSign? {
    if sign == last {
      count += 1
    } else {
      last = sign
      count = 1
    }
    if sign == nil {
      reported = nil
      return nil
    }
    // Report a held sign once, not on every frame.
    if count >= framesNeeded, reported != sign {
      reported = sign
      return sign
    }
    return nil
  }
}

/// How loud Sidekick's own speech is. The glasses' system volume is not something an app can read
/// or set, so this only scales Sidekick's audio.
enum SpeechVolume {
  static let key = "speechVolume"
  static let step: Float = 0.15
  static let lowest: Float = 0.1

  static func clamp(_ value: Float) -> Float { min(1, max(lowest, value)) }

  static func load(from store: UserDefaults = .standard) -> Float {
    store.object(forKey: key) == nil ? 1 : clamp(store.float(forKey: key))
  }
}
