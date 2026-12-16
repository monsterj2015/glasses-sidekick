import Foundation

/// The rules of "camera on": a camera the wearer starts on purpose so that hand signs can be
/// read for a short while (SPEC section 3). Pure, so it is unit tested.
///
/// Sidekick never starts it by itself. While it runs the glasses' capture LED is on, as for
/// any capture. Frames are looked at in memory on the phone and dropped; none is stored or
/// uploaded unless a sign asks for a photo, which then goes the way every photo does.
enum CameraOnRules {
  static let shortest = 10.0
  static let longest = 120.0
  static let standard = 30.0
  /// The phone's battery level below which the camera is not kept on.
  static let lowBattery: Float = 0.15

  static func seconds(_ wanted: Double?) -> Double {
    min(max(wanted ?? standard, shortest), longest)
  }

  /// "Sidekick, camera on" and "camera off". Nil for anything else.
  static func command(_ said: String) -> Bool? {
    guard
      let found = PhoneActionParser.groups(
        #"^\W*(?:(?:hey |ok )?sidekick\W+)?(?:turn |switch )?(?:the |my )?camera (on|off)\W*$"#, said)
        ?? PhoneActionParser.groups(
          #"^\W*(?:(?:hey |ok )?sidekick\W+)?(?:turn |switch )(on|off) (?:the |my )?camera\W*$"#, said)
    else { return nil }
    return found[1].lowercased() == "on"
  }

  /// Why the camera must not be on right now, or nil if it may be. `battery` is 0 to 1, or
  /// negative when the phone does not report one.
  static func blocked(battery: Float, lowPowerMode: Bool, thermal: ProcessInfo.ThermalState) -> String? {
    if thermal == .serious || thermal == .critical { return "the phone is too warm" }
    if battery >= 0, battery < lowBattery { return "the phone's battery is under 15%" }
    if lowPowerMode { return "the phone is in Low Power Mode" }
    return nil
  }

  /// The camera's share of the glasses' battery for one stretch, as a plain sentence.
  ///
  /// The figure rests on one stated assumption, not a measurement: that streaming video
  /// empties a full pair of glasses in about an hour. Meta publishes no number for a DAT
  /// stream. It is replaced by a measured one after the first test on real glasses.
  static let assumedMinutesOfStreaming = 60.0

  static func batteryNote(seconds: Double) -> String {
    let percent = seconds / 60 / assumedMinutesOfStreaming * 100
    let each = percent < 1 ? String(format: "about %.1f%%", percent) : String(format: "about %.0f%%", percent)
    let uses = Int((10 / percent).rounded())
    return
      "A guess, not a measurement: if streaming empties the glasses in about an hour, each \(Int(seconds)) seconds of camera uses \(each) of a full charge, so roughly \(uses) uses cost 10%. It ends early when you turn it off. To be measured on real glasses."
  }
}
