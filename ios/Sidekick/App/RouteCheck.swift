import AVFoundation

/// The glasses check's microphone and speaker steps: a pass only when the route is the glasses,
/// and otherwise which device the phone is using. In the phone test of Dec 18 both steps passed
/// on AirPods ("over hands-free"). Pure, so it is unit tested.
enum RouteCheck {
  /// One end of the route: the port's kind and its name as iOS shows it.
  struct Port: Equatable {
    var type: AVAudioSession.Port
    var name: String

    init(type: AVAudioSession.Port, name: String) {
      self.type = type
      self.name = name
    }

    init?(_ port: AVAudioSessionPortDescription?) {
      guard let port else { return nil }
      type = port.portType
      name = port.portName
    }
  }

  /// Meta's glasses by name: "Ray-Ban Meta ...", "Oakley Meta ...", "Meta Ray-Ban Display".
  static func isGlasses(_ name: String) -> Bool {
    let lower = name.lowercased()
    return lower.contains("meta") || lower.contains("ray-ban") || lower.contains("rayban") || lower.contains("oakley")
  }

  private static let bluetooth: [AVAudioSession.Port] = [.bluetoothHFP, .bluetoothA2DP, .bluetoothLE]

  private static func using(_ port: Port?) -> String {
    guard let port else { return "no microphone" }
    return port.type == .bluetoothHFP ? "\(port.name) (hands-free)" : port.name
  }

  /// The microphone step: `input` is the route's input now, `offered` every input the phone
  /// could use.
  static func microphone(input: Port?, offered: [Port]) -> (CheckResult, String) {
    if let input, input.type == .bluetoothHFP, isGlasses(input.name) {
      return (.pass, "\(input.name) over hands-free")
    }
    if offered.contains(where: { $0.type == .bluetoothHFP && isGlasses($0.name) }) {
      return (.fail, "The glasses offer a microphone but the phone is using \(using(input)). Turn Listening on.")
    }
    return (.fail, "The glasses' microphone is not offered (no hands-free connection); the phone is using \(using(input)).")
  }

  /// The speaker step: `output` is the route's output now; `pressed` says the capture button
  /// was pressed when asked (the glasses' buttons are on).
  static func speaker(output: Port?, pressed: Bool) -> (CheckResult, String) {
    guard let output else { return (.fail, "Sound goes nowhere, not the glasses") }
    if bluetooth.contains(output.type), isGlasses(output.name) {
      return (.pass, pressed ? "Heard on \(output.name)" : "Sound goes to \(output.name) (not confirmed by a press)")
    }
    let press = pressed ? ", though the capture button was pressed" : ""
    return (.fail, "Sound goes to \(output.name), not the glasses\(press)")
  }
}
