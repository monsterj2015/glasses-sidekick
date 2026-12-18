import Foundation

/// The Brain 2.0 switches on the phone (SPEC section 3, "Brain"). Each is off until Collan turns
/// it on after its phone test, so the Dec 25 glasses test runs on a known-good build. The PC's
/// own Brain 2.0 switches are `SIDEKICK_*` environment flags, shown under "Switched on the PC".
struct BrainFlags: Equatable {
  /// Apple's on-device model answers plain questions when the PC can't be reached.
  var offlineBrain = false

  static let names = ["offlineBrain"]

  private var values: [Bool] { [offlineBrain] }

  private init(on: (String) -> Bool) {
    offlineBrain = on("offlineBrain")
  }

  init() {}

  /// UI tests pass the switches at launch, for example "offlineBrain".
  static func load(from store: UserDefaults = .standard, launch: String? = nil) -> BrainFlags {
    if let launch {
      let on = Set(launch.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
      return BrainFlags { on.contains($0) }
    }
    return BrainFlags { store.bool(forKey: "brain.\($0)") }
  }

  func save(to store: UserDefaults = .standard) {
    for (name, value) in zip(Self.names, values) { store.set(value, forKey: "brain.\(name)") }
  }

  var anyOn: Bool { values.contains(true) }
}
