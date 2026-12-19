import SwiftUI

/// One haptic vocabulary, the same on every screen (Round B.3 Part C): a light tap when
/// Sidekick heard you, success when something was saved, a warning when the PC can't be
/// reached, and an error for a failure. Pausing and resuming, the privacy control, is the one
/// heavy tap; pickers tick. Silent mode's counted buzzes are their own language and stay.
enum Haptics {
  static let heard = SensoryFeedback.impact(weight: .light)
  static let saved = SensoryFeedback.success
  static let offline = SensoryFeedback.warning
  static let failed = SensoryFeedback.error
  static let privacy = SensoryFeedback.impact(weight: .heavy)
  static let picked = SensoryFeedback.selection

  /// The haptic for a change of Sidekick's state. A reply arriving has none of its own: a
  /// reply that saved something gets `saved`, from the reply itself.
  static func forState(from before: SidekickState, to now: SidekickState) -> SensoryFeedback? {
    if now == .paused || before == .paused { return privacy }
    switch now {
    case .listening: return heard
    // Heard once per command: a typed or tapped command has no listening before it.
    case .thinking: return before == .listening ? nil : heard
    case .offline: return offline
    case .error: return failed
    case .speaking, .idle, .paused: return nil
    }
  }
}
