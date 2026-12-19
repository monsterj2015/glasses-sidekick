import Foundation

/// The Brain 2.0 switches on the phone (SPEC section 3, "Brain"). Each is off until Collan turns
/// it on after its phone test, so the Dec 25 glasses test runs on a known-good build. The PC's
/// own Brain 2.0 switches are `SIDEKICK_*` environment flags, shown under "Switched on the PC".
struct BrainFlags: Equatable {
  /// Apple's on-device model answers plain questions when the PC can't be reached.
  var offlineBrain = false
  /// A few sentences from saved data when the glasses go on in the morning (needs the PC's
  /// SIDEKICK_MORNING_BRIEF too).
  var morningBrief = false

  /// "Next time I'm at Costco ...": places near the phone are watched with geofences, and
  /// things are looked for in photos it takes anyway (needs the PC's SIDEKICK_TRIGGERS too).
  var triggers = false

  /// A nudge that is not urgent waits until no one has spoken for a while.
  var quietMoments = false
  /// Things marked "keep" come back as short spoken quizzes (needs the PC's SIDEKICK_REVIEW).
  var review = false

  /// Counts what leaves the phone, for the "What left my phone" card on the Status tab.
  var whatLeft = false

  static let names = ["offlineBrain", "morningBrief", "triggers", "quietMoments", "review", "whatLeft"]

  private var values: [Bool] { [offlineBrain, morningBrief, triggers, quietMoments, review, whatLeft] }

  private init(on: (String) -> Bool) {
    offlineBrain = on("offlineBrain")
    morningBrief = on("morningBrief")
    triggers = on("triggers")
    quietMoments = on("quietMoments")
    review = on("review")
    whatLeft = on("whatLeft")
  }

  init() {}

  /// UI tests pass the switches at launch, for example "offlineBrain,morningBrief".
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
