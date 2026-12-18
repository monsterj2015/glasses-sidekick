import Foundation

/// What the glasses check waits on inside the app: a glasses input, the speaker going quiet,
/// the controls connecting. `AppModel` resolves them as the events come; `GlassesCheck` waits
/// through the check methods in `AppModel+GlassesCheck.swift`. Each wait has a time limit that
/// logs when it runs out (`Pending`).
@MainActor final class CheckWaits {
  /// Set while a step waits for an input; an input it matches is the check's, not a command.
  private var inputMatches: ((String) -> Bool)?
  private let heard = Pending<String>()
  /// Resolved by the speaker when it has said its sentence and gone quiet.
  let speakerQuiet = Pending<Bool>()
  /// Resolved when the controls for the switches that are on are connected.
  let controlsReady = Pending<Bool>()

  /// True while a step waits for an input (its matcher is set and the wait is on).
  var waitingForInput: Bool { inputMatches != nil && heard.isWaiting }

  /// Offers `input` to the waiting step. True when the step takes it, so the caller does not
  /// act on it. False when no step waits or the input is not the one waited for.
  func take(_ input: String) -> Bool {
    guard let matches = inputMatches, matches(input) else { return false }
    inputMatches = nil
    heard.resolve(input)
    return true
  }

  /// Waits for an input that `matches`. Nil after `seconds`, and the step waits no more.
  func waitForInput(_ seconds: Double, matches: @escaping (String) -> Bool) async -> String? {
    inputMatches = matches
    let input = await heard.wait(upTo: seconds, for: "an input in the glasses check")
    inputMatches = nil
    return input
  }
}
