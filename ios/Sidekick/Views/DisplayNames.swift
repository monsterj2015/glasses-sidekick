import Foundation

/// Plain words for values that come from iOS, the glasses SDK or the code itself. Only the
/// screen gets these; the logs keep the raw values. Pure, so each one is unit tested.
enum DisplayNames {
  // MARK: Voices

  /// "Lee (Premium)" -> "Lee": iOS writes the quality into an enhanced or premium voice's name.
  /// Every quality mark comes off, in any case: the offline voice row showed "Lee (Premium)
  /// (Premium)" (Dec 19), iOS's mark and the app's own.
  static func voice(_ name: String) -> String {
    var trimmed = name.trimmingCharacters(in: .whitespaces)
    var cut = true
    while cut {
      cut = false
      for quality in [" (premium)", " (enhanced)", " (standard)"] where trimmed.lowercased().hasSuffix(quality) {
        trimmed = String(trimmed.dropLast(quality.count)).trimmingCharacters(in: .whitespaces)
        cut = true
      }
    }
    return trimmed
  }

  /// What the phone-voice picker shows for each voice: the plain name, with the quality when
  /// two voices would otherwise read the same ("Ava · Premium", "Ava · Enhanced"), and the
  /// language when that isn't enough either ("Eddy · en-GB", "Eddy · en-US").
  static func voiceTitles(_ voices: [LocalVoice]) -> [String: String] {
    let names = voices.map { voice($0.name) }
    var titles: [String: String] = [:]
    for (index, item) in voices.enumerated() {
      let same = voices.indices.filter { names[$0] == names[index] }
      if same.count == 1 {
        titles[item.id] = names[index]
      } else if same.filter({ voices[$0].quality == item.quality }).count == 1 {
        titles[item.id] = "\(names[index]) \u{00B7} \(item.qualityLabel)"
      } else {
        titles[item.id] = "\(names[index]) \u{00B7} \(item.language)"
      }
    }
    return titles
  }

  /// "Automatic: Lee", or "Automatic" when no voice is installed yet.
  static func automaticVoice(_ best: LocalVoice?) -> String {
    best.map { "Automatic: \(voice($0.name))" } ?? "Automatic"
  }

  // MARK: Effects and the recogniser

  /// "Automatic · Full": the automatic choice, and the level it has picked now.
  static func automaticEffects(now level: Theme.Effects) -> String {
    "Automatic \u{00B7} \(level.title)"
  }

  /// The recogniser in use, from `Listener.Kind`'s raw value.
  static func recogniser(_ raw: String) -> String {
    switch raw {
    case "SpeechAnalyzer": return "Apple (new)"
    case "older recogniser": return "Apple (older)"
    case "none": return "None"
    default: return raw
    }
  }

  // MARK: Glasses

  /// Which way the last glasses photo came, from `GlassesCamera.lastPhotoPath`.
  static func photoPath(_ raw: String) -> String {
    switch raw {
    case "stream": return "From video"
    case "high-quality": return "Photo mode"
    case "none": return "None yet"
    default: return raw
    }
  }

  /// The glasses' name as DAT gives it, said once: "Simulated Ray-Ban Meta #1" and model
  /// "Ray-Ban Meta" -> "Ray-Ban Meta (simulated)".
  static func glasses(name: String, model: String) -> String {
    let name = name.trimmingCharacters(in: .whitespaces)
    let model = model.trimmingCharacters(in: .whitespaces)
    if name.lowercased().hasPrefix("simulated") {
      return "\(model.isEmpty ? "Glasses" : model) (simulated)"
    }
    if name.isEmpty { return model }
    if model.isEmpty || name.localizedCaseInsensitiveContains(model) { return name }
    return "\(name) (\(model))"
  }

  /// A glasses input by its control id: "touch_double" -> "Double tap".
  static func input(_ id: String) -> String {
    switch id {
    case "capture_short": return "Capture button press"
    case "capture_double": return "Capture button double press"
    case "capture_hold": return "Capture button hold"
    case "touch_double": return "Double tap"
    case "touch_tap": return "Single tap"
    case "swipe_up": return "Swipe up"
    case "swipe_down": return "Swipe down"
    case "swipe_left": return "Swipe left"
    case "swipe_right": return "Swipe right"
    case "nod": return "Nod"
    case "shake": return "Head shake"
    case "donned": return "Glasses put on"
    case "hey_meta": return "Hey Meta"
    default:
      let words = id.replacingOccurrences(of: "_", with: " ")
      return words.prefix(1).uppercased() + words.dropFirst()
    }
  }

  // MARK: Money

  /// Dollars, always with 2 decimals: "$0.08", never "$0.0756". An amount above zero that
  /// would round to nothing is "<$0.01", so a paid reply never looks free.
  static func money(_ usd: Double) -> String {
    if usd > 0, usd < 0.005 { return "<$0.01" }
    return String(format: "$%.2f", usd)
  }

  // MARK: The microphone

  /// The microphone in use. Only Meta's glasses are "glasses"; anything else over Bluetooth
  /// hands-free (AirPods, a headset) is named with "(hands-free)" (Dec 18 phone test: AirPods
  /// were shown as glasses).
  static func microphone(name: String?, handsFree: Bool) -> String {
    guard let name, !name.isEmpty else { return "No microphone" }
    guard handsFree else { return name }
    return RouteCheck.isGlasses(name) ? "\(name) (glasses, hands-free)" : "\(name) (hands-free)"
  }
}
