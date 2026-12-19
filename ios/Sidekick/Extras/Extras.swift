import Foundation

/// Switches for the features added in December 2026 (SPEC section 3, "Extras"). Every one is
/// off until it is turned on in Settings > New features, and the app works the same as
/// before with all of them off.
struct ExtraFlags: Equatable {
  /// Read QR codes and barcodes in a photo, on the phone.
  var codes = false
  /// A row of one-tap commands on the main screen.
  var chips = false
  /// Timers, alarms, reminders, calendar events, directions, "where am I", calls and messages,
  /// done by the phone itself from keyword rules.
  var phoneActions = false
  /// A tap on the screen, a capture press or a double tap stops speech and listens again.
  var interrupt = false
  /// An encrypted copy of spots, reminders and the shopping list, for when the PC is unreachable.
  var phoneCopy = false
  /// The phone asks Claude itself, with its own key, when the PC is unreachable.
  var directMode = false

  static let names = ["codes", "chips", "phoneActions", "interrupt", "phoneCopy", "directMode"]

  private var values: [Bool] { [codes, chips, phoneActions, interrupt, phoneCopy, directMode] }

  private init(on: (String) -> Bool) {
    codes = on("codes")
    chips = on("chips")
    phoneActions = on("phoneActions")
    interrupt = on("interrupt")
    phoneCopy = on("phoneCopy")
    directMode = on("directMode")
  }

  init() {}

  /// UI tests pass the switches at launch, for example "chips,codes".
  static func load(from store: UserDefaults = .standard, launch: String? = nil) -> ExtraFlags {
    if let launch {
      let on = Set(launch.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
      return ExtraFlags { on.contains($0) }
    }
    return ExtraFlags { store.bool(forKey: "extra.\($0)") }
  }

  func save(to store: UserDefaults = .standard) {
    for (name, value) in zip(Self.names, values) { store.set(value, forKey: "extra.\(name)") }
  }

  var anyOn: Bool { values.contains(true) }
}

/// A reply the phone made by itself, without the backend.
struct LocalReply: Equatable {
  var speech: String
  var display: String
  /// Shown beside the reply, such as "On the phone".
  var route = "On the phone"
  /// BCP 47 code when the speech is not English.
  var lang: String?
  /// False for "couldn't do it", which gets two buzzes in silent mode.
  var ok = true
  /// `speech` as kept clips in the PC's voice (the time), for when the PC can't make the audio.
  var pieces: [String]? = nil
}
