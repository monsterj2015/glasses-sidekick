import CoreGraphics
import Foundation

// Silent controls (SPEC section 3): the logic, with no SDK and no camera in it, so every piece
// can be unit tested. The mapping itself lives on the backend (sidekick/controls.py). The phone
// downloads it, keeps a copy for when the backend is out of reach, and recognises the inputs.

/// Sidekick is either idle or waiting on an answer, and every input has a binding for each.
enum ControlContext: String, CaseIterable, Codable, Identifiable {
  case idle, answering

  var id: String { rawValue }
  /// Short, so the two pickers sit side by side on one line each.
  var title: String { self == .idle ? "When idle" : "While talking" }
}

/// One thing the wearer can do: a hand sign, a button press, a nod.
struct ControlInput: Codable, Equatable, Identifiable {
  var id: String
  var group: String
  var title: String
  /// "exposed" (the glasses send it to apps), "indirect" (only a side effect is seen) or "phone".
  var via: String
  var note: String?
}

/// One thing Sidekick can do in response. The list comes from the backend, so a new mode shows
/// up here without a new build.
struct ControlAction: Codable, Equatable, Identifiable {
  var id: String
  var title: String
  /// What a picker shows once it is chosen ("Stop" for "Stop talking"). Older backends leave
  /// it out, and the title is used.
  var short: String?
  /// For a mode: the words to send, and whether a photo goes with them.
  var say: String?
  var photo: Bool?
}

struct ControlBinding: Codable, Equatable {
  var on: Bool
  var action: String
  /// Only for the "say" action: the command typed in by the wearer.
  var text: String
  var photo: Bool

  static let nothing = ControlBinding(on: false, action: "none", text: "", photo: false)
}

struct ControlsMapping: Codable, Equatable {
  var updated_at: String?
  /// How long a hand sign must be held.
  var hold_seconds: Double
  /// The put-on brief is spoken at most once in this many hours.
  var brief_hours: Double
  /// "Camera on" switches itself off after this long with no sign. Absent from older backends.
  var camera_seconds: Double?
  /// Replies are buzzed on the phone instead of spoken.
  var silent_mode: Bool
  var bindings: [String: [String: ControlBinding]]

  func binding(_ input: String, _ context: ControlContext) -> ControlBinding {
    bindings[input]?[context.rawValue] ?? .nothing
  }

  /// The binding to act on, or nil when the input is off or does nothing in this context.
  func active(_ input: String, _ context: ControlContext) -> ControlBinding? {
    let found = binding(input, context)
    return found.on && found.action != "none" ? found : nil
  }

  mutating func set(_ binding: ControlBinding, for input: String, _ context: ControlContext) {
    bindings[input, default: [:]][context.rawValue] = binding
  }

  /// Which parts of the glasses have something assigned, in either context.
  var inputNeeds: InputNeeds {
    func assigned(_ input: String) -> Bool {
      active(input, .idle) != nil || active(input, .answering) != nil
    }
    let names = Array(bindings.keys)
    return InputNeeds(
      touchpad: names.contains { ($0 == "touch_double" || $0.hasPrefix("swipe_")) && assigned($0) },
      captureButton: names.contains { $0.hasPrefix("capture_") && assigned($0) })
  }
}

/// The surfaces of the glasses Sidekick asks to hear from. Only the ones with something
/// assigned are asked for; the rest stay with the glasses.
struct InputNeeds: Equatable {
  var touchpad: Bool
  var captureButton: Bool

  static let none = InputNeeds(touchpad: false, captureButton: false)
  static let all = InputNeeds(touchpad: true, captureButton: true)
  var any: Bool { touchpad || captureButton }
}

/// What GET /v1/controls returns.
struct ControlsBundle: Codable, Equatable {
  var inputs: [ControlInput]
  var actions: [ControlAction]
  var mapping: ControlsMapping
  /// Warnings from the backend about bindings that get in each other's way.
  var conflicts: [String]
  /// Numbers the PC tunes (backend/sidekick/tuning.py). GET only; older backends leave it out.
  var tuning: Tuning?
  /// The version of the recognisers' word list; a new one is fetched when it changes.
  var vocabulary_version: String?

  static let storageKey = "controlsBundle"

  func action(_ id: String) -> ControlAction? { actions.first { $0.id == id } }
  func input(_ id: String) -> ControlInput? { inputs.first { $0.id == id } }
  func title(_ input: String) -> String { self.input(input)?.title ?? input }

  /// Group names in the order the backend lists them.
  var groups: [String] {
    var seen: [String] = []
    for input in inputs where !seen.contains(input.group) { seen.append(input.group) }
    return seen
  }

  /// The copy kept on the phone, used until the backend answers.
  static func load(from store: UserDefaults = .standard) -> ControlsBundle? {
    store.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(ControlsBundle.self, from: $0) }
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
  /// Hand signs, read from camera frames while the camera is on for a photo.
  var handSigns = false
  /// "Camera on": the wearer can start the camera so hand signs are read for a while.
  var cameraOn = false
  /// Pocket mode: keep working with the phone locked (wake word, background upload, upkeep).
  var pocketMode = false
  /// A spoken brief when the glasses are put on.
  var wearBrief = false
  /// The iPhone's Action Button, through an App Intent.
  var actionButton = false
  /// DAT Camera.photo, the standalone high-quality photo, with the stream photo as fallback.
  var hqPhoto = false
  /// Wi-Fi Aware pairing for camera streams (the entitled build only).
  var wifiAware = false

  static let names = [
    "inputs", "headGestures", "handSigns", "wearBrief", "actionButton", "cameraOn", "pocketMode", "hqPhoto", "wifiAware",
  ]

  private init(on: (String) -> Bool) {
    inputs = on("inputs")
    headGestures = on("headGestures")
    handSigns = on("handSigns")
    wearBrief = on("wearBrief")
    actionButton = on("actionButton")
    cameraOn = on("cameraOn")
    pocketMode = on("pocketMode")
    hqPhoto = on("hqPhoto")
    wifiAware = on("wifiAware")
  }

  init(
    inputs: Bool = false, headGestures: Bool = false, handSigns: Bool = false, wearBrief: Bool = false,
    actionButton: Bool = false, cameraOn: Bool = false,
    pocketMode: Bool = false, hqPhoto: Bool = false, wifiAware: Bool = false
  ) {
    self.inputs = inputs
    self.headGestures = headGestures
    self.handSigns = handSigns
    self.wearBrief = wearBrief
    self.actionButton = actionButton
    self.cameraOn = cameraOn
    self.pocketMode = pocketMode
    self.hqPhoto = hqPhoto
    self.wifiAware = wifiAware
  }

  static func load(from store: UserDefaults = .standard, launch: String? = nil) -> FeatureFlags {
    // UI tests pass the flags at launch, for example "inputs,headGestures".
    if let launch {
      let on = Set(launch.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
      return FeatureFlags { on.contains($0) }
    }
    return FeatureFlags { store.bool(forKey: "flag.\($0)") }
  }

  func save(to store: UserDefaults = .standard) {
    let values = [inputs, headGestures, handSigns, wearBrief, actionButton, cameraOn, pocketMode, hqPhoto, wifiAware]
    for (name, value) in zip(Self.names, values) { store.set(value, forKey: "flag.\(name)") }
  }

  var anyOn: Bool { inputs || headGestures || handSigns || wearBrief || actionButton }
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

  /// A press arrived at `ms`. Returns the input to act on now, if any.
  mutating func press(_ press: Press, at ms: Int64) -> String? {
    switch press {
    case .short:
      pendingShortAt = ms
      return nil
    case .double:
      pendingShortAt = nil
      return "capture_double"
    case .hold:
      pendingShortAt = nil
      return "capture_hold"
    }
  }

  /// Call once the window has passed. Returns the short press if nothing replaced it.
  mutating func due(at ms: Int64) -> String? {
    guard let started = pendingShortAt, ms - started >= window else { return nil }
    pendingShortAt = nil
    return "capture_short"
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

/// The hand signs Sidekick knows. The raw values are the backend's input names.
enum HandSign: String, CaseIterable, Equatable, Sendable {
  case finger1 = "finger_1"
  case finger2 = "finger_2"
  case finger3 = "finger_3"
  case finger4 = "finger_4"
  case openPalm = "open_palm"
  case thumbsUp = "thumbs_up"
  case thumbsDown = "thumbs_down"
  case point
  case frame
}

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
    /// The knuckle at the base of the index finger, for telling which way it points.
    var indexBase: CGPoint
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

  /// Thumb and index out, the rest curled: one half of a two-hand frame.
  static func isCorner(_ hand: Hand) -> Bool {
    guard hand.tips.count == 5, hand.middles.count == 5 else { return false }
    return extended(hand) == [true, true, false, false, false]
  }

  /// Which way the index finger points, as a unit vector (y up).
  static func pointing(_ hand: Hand) -> CGVector {
    let dx = hand.tips[1].x - hand.indexBase.x
    let dy = hand.tips[1].y - hand.indexBase.y
    let length = max(hypot(dx, dy), 0.0001)
    return CGVector(dx: dx / length, dy: dy / length)
  }

  static func classify(_ hand: Hand) -> HandSign? {
    guard hand.tips.count == 5, hand.middles.count == 5 else { return nil }
    let straight = extended(hand)
    let thumb = straight[0]
    let fingers = Array(straight.dropFirst())
    let size = distance(hand.middles[2], hand.wrist)
    switch fingers.filter({ $0 }).count {
    case 4:
      return thumb ? .openPalm : .finger4
    case 3:
      // Index, middle and ring. Other threes are too easy to make by accident.
      return fingers == [true, true, true, false] ? .finger3 : nil
    case 2:
      return fingers == [true, true, false, false] ? .finger2 : nil
    case 1:
      guard fingers[0] else { return nil }
      // One finger held up is a count. A finger aimed anywhere else is pointing. A finger
      // aimed away from the camera looks short, so a short finger is pointing too.
      let way = pointing(hand)
      let length = distance(hand.tips[1], hand.indexBase)
      let upright = way.dy > 0.85
      return upright && length > size * 0.6 ? .finger1 : .point
    default:
      // A fist with the thumb out: up or down by where the thumb tip is against the wrist.
      guard thumb else { return nil }
      let rise = hand.tips[0].y - hand.wrist.y
      if rise > size * 0.6 { return .thumbsUp }
      if rise < -size * 0.6 { return .thumbsDown }
      return nil
    }
  }

  /// One or two hands. Two corners make a frame; otherwise the first hand decides.
  static func classify(_ hands: [Hand]) -> HandSign? {
    if hands.count >= 2, hands.prefix(2).allSatisfy(isCorner) { return .frame }
    return hands.first.flatMap { classify($0) }
  }
}

/// A sign only counts once it has been held still for a set time, and then counts once.
struct SignHold {
  var seconds: Double
  /// One frame where the hand was lost does not start the count again.
  var missesAllowed = 1
  private var current: String?
  private var since = 0.0
  private var misses = 0
  private var reported = false

  init(seconds: Double = 0.5) { self.seconds = seconds }

  mutating func reset() {
    current = nil
    misses = 0
    reported = false
  }

  /// Feed what one frame showed. Returns the sign at the moment it has been held long enough.
  mutating func add(_ sign: String?, at time: Double) -> String? {
    if sign == nil, current != nil, misses < missesAllowed {
      misses += 1
      return nil
    }
    if sign != current {
      current = sign
      since = time
      reported = false
    }
    misses = 0
    guard let sign, !reported, time - since >= seconds else { return nil }
    reported = true
    return sign
  }
}

/// Where to crop a photo when the wearer points at something: a square a little beyond the
/// fingertip, in the direction the finger points.
enum PointCrop {
  /// `fingertip` and `direction` are in Vision coordinates (0 to 1, y up). The result is in
  /// pixels with y down, ready for cropping an image of `size`.
  static func rect(fingertip: CGPoint, direction: CGVector, size: CGSize) -> CGRect {
    let short = min(size.width, size.height)
    let side = short * 0.45
    let reach = short * 0.18
    let centerX = fingertip.x * size.width + direction.dx * reach
    let centerY = (1 - fingertip.y) * size.height - direction.dy * reach
    let x = min(max(centerX - side / 2, 0), size.width - side)
    let y = min(max(centerY - side / 2, 0), size.height - side)
    return CGRect(x: x, y: y, width: side, height: side).integral
  }
}

/// Short sounds that say which input was recognised, so the wearer need not look at the phone.
/// Every hand sign has its own pattern.
enum Earcon {
  struct Tone: Equatable {
    var hz: Double
    var seconds: Double
  }

  private static func beeps(_ count: Int, hz: Double = 880) -> [Tone] {
    var tones: [Tone] = []
    for index in 0..<count {
      if index > 0 { tones.append(Tone(hz: 0, seconds: 0.05)) }
      tones.append(Tone(hz: hz, seconds: 0.07))
    }
    return tones
  }

  static func pattern(for name: String) -> [Tone] {
    switch name {
    case "finger_1": return beeps(1)
    case "finger_2": return beeps(2)
    case "finger_3": return beeps(3)
    case "finger_4": return beeps(4)
    case "open_palm": return [Tone(hz: 330, seconds: 0.25)]
    case "thumbs_up": return [Tone(hz: 660, seconds: 0.08), Tone(hz: 990, seconds: 0.12)]
    case "thumbs_down": return [Tone(hz: 660, seconds: 0.08), Tone(hz: 440, seconds: 0.12)]
    case "point": return [Tone(hz: 1320, seconds: 0.04), Tone(hz: 0, seconds: 0.03), Tone(hz: 1320, seconds: 0.04)]
    case "frame": return [Tone(hz: 523, seconds: 0.07), Tone(hz: 659, seconds: 0.07), Tone(hz: 784, seconds: 0.1)]
    case "camera_on": return [Tone(hz: 523, seconds: 0.06), Tone(hz: 784, seconds: 0.09)]
    case "camera_off": return [Tone(hz: 784, seconds: 0.06), Tone(hz: 523, seconds: 0.09)]
    case "listening": return [Tone(hz: 740, seconds: 0.06), Tone(hz: 880, seconds: 0.06)]
    // The talk button: one low tick going down, a rising pair when the command is on its way.
    case "press": return [Tone(hz: 587, seconds: 0.04)]
    case "release": return [Tone(hz: 587, seconds: 0.04), Tone(hz: 784, seconds: 0.05)]
    default: return [Tone(hz: 700, seconds: 0.08)]
    }
  }

  /// How long a pattern lasts.
  static func seconds(_ tones: [Tone]) -> Double { tones.reduce(0) { $0 + $1.seconds } }

  /// A mono 16-bit WAV of the tones. A tone of 0 Hz is silence.
  static func wav(_ tones: [Tone], sampleRate: Int = 22050) -> Data {
    var samples: [Int16] = []
    for tone in tones {
      let count = Int(tone.seconds * Double(sampleRate))
      for index in 0..<count {
        guard tone.hz > 0 else {
          samples.append(0)
          continue
        }
        // A short fade at each end avoids a click.
        let edge = min(Double(index), Double(count - 1 - index)) / (0.005 * Double(sampleRate))
        let level = 0.5 * min(1, max(0, edge))
        let value = sin(2 * Double.pi * tone.hz * Double(index) / Double(sampleRate)) * level
        samples.append(Int16(value * Double(Int16.max)))
      }
    }
    func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
      withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
    let dataSize = UInt32(samples.count * 2)
    var out = Data("RIFF".utf8)
    out.append(bytes(36 + dataSize))
    out.append(Data("WAVEfmt ".utf8))
    out.append(bytes(UInt32(16)))
    out.append(bytes(UInt16(1)))  // PCM
    out.append(bytes(UInt16(1)))  // mono
    out.append(bytes(UInt32(sampleRate)))
    out.append(bytes(UInt32(sampleRate * 2)))
    out.append(bytes(UInt16(2)))
    out.append(bytes(UInt16(16)))
    out.append(Data("data".utf8))
    out.append(bytes(dataSize))
    for sample in samples { out.append(bytes(sample)) }
    return out
  }
}

/// The put-on brief is spoken at most once every few hours.
enum BriefLimiter {
  static func due(last: Date?, now: Date, hours: Double) -> Bool {
    guard let last else { return true }
    return now.timeIntervalSince(last) >= hours * 3600
  }
}

/// Counts likely false triggers: an input whose action the wearer stops within a few seconds.
/// The count goes to the backend log, and the dashboard shows the rate.
struct UndoTracker {
  var seconds = 5.0
  private var last: (input: String, at: Double)?

  /// Call for every input acted on. Returns the earlier input this one has just undone, if any.
  mutating func acted(_ input: String, action: String, at time: Double) -> String? {
    guard action == "stop" else {
      last = (input, time)
      return nil
    }
    let earlier = last
    last = nil
    guard let earlier, time - earlier.at <= seconds, earlier.input != input else { return nil }
    return earlier.input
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
