import Foundation

/// How one input is shown and switched in the gesture editor. Pure, so it can be tested.
enum GestureLook {
  /// The SF Symbol for an input, from its id.
  static func symbol(_ input: String) -> String {
    switch input {
    case "open_palm": return "hand.raised"
    case "thumbs_up": return "hand.thumbsup"
    case "thumbs_down": return "hand.thumbsdown"
    case "point", "finger_1": return "hand.point.up"
    case "frame": return "viewfinder"
    case "nod": return "arrow.up.and.down"
    case "shake": return "arrow.left.and.right"
    case "donned": return "eyeglasses"
    case "action_button": return "iphone.gen3"
    default: break
    }
    if input.hasPrefix("finger_") { return "hand.raised.fingers.spread" }
    if input.hasPrefix("capture_") { return "button.programmable" }
    if input.hasPrefix("swipe_") { return "hand.draw" }
    if input.hasPrefix("touch_") { return "hand.tap" }
    return "hand.tap"
  }

  /// The input's one switch: on when it does something in either context.
  static func isOn(_ mapping: ControlsMapping, _ input: String) -> Bool {
    ControlContext.allCases.contains { mapping.active(input, $0) != nil }
  }

  /// Whether a binding could be switched on as it stands: it needs an action, and a custom
  /// command needs its words.
  static func usable(_ binding: ControlBinding) -> Bool {
    binding.action != "none" && !(binding.action == "say" && binding.text.isEmpty)
  }

  /// Turns the whole input off, or back on with the actions it had. Off keeps the choices,
  /// so on brings them back.
  static func set(on: Bool, input: String, in mapping: inout ControlsMapping) {
    for context in ControlContext.allCases {
      var binding = mapping.binding(input, context)
      binding.on = on && usable(binding)
      mapping.set(binding, for: input, context)
    }
  }

  /// What a context's picker shows as chosen: the action, or "none" while it is off.
  static func chosen(_ binding: ControlBinding) -> String {
    binding.on ? binding.action : "none"
  }

  /// Picking an action switches that context on; picking "Nothing" switches it off and
  /// keeps the action it had.
  static func choose(_ action: String, for binding: inout ControlBinding) {
    if action == "none" {
      binding.on = false
    } else {
      binding.action = action
      binding.on = usable(binding)
    }
  }

  /// "Right now this would take a photo and ask." Uses the idle mapping, because the test
  /// runs while nothing is being answered.
  static func wouldDo(_ sign: String?, bundle: ControlsBundle) -> String {
    guard let sign else { return "Hold a sign in front of the camera." }
    guard let binding = bundle.mapping.active(sign, .idle) else { return "Right now this would do nothing: it is switched off." }
    if binding.action == "say" { return "Right now this would send \u{201C}\(binding.text)\u{201D}." }
    let title = bundle.action(binding.action)?.title ?? binding.action
    return "Right now this would: \(title.prefix(1).lowercased() + title.dropFirst())."
  }
}

/// How far a held hand sign has come, 0 to 1, for the ring in "Try it". It follows the same
/// rule as the real recogniser: the same sign, frame after frame, for the hold time.
struct HoldMeter {
  var seconds: Double
  private var current: String?
  private var since = 0.0

  init(seconds: Double) { self.seconds = seconds }

  mutating func add(_ sign: String?, at time: Double) -> Double {
    guard let sign else {
      current = nil
      return 0
    }
    if sign != current {
      current = sign
      since = time
    }
    guard seconds > 0 else { return 1 }
    return min(1, max(0, (time - since) / seconds))
  }
}
