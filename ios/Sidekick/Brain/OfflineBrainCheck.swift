import Foundation

/// Settings > Brain 2.0 > "Try ten questions": runs ten plain general-knowledge questions
/// through the phone's model and says how many it answered itself, so a change to the
/// instructions can be checked on the phone in a minute. Nothing leaves the phone; the log
/// gets the counts and the questions put off, never the answers.
@MainActor
final class OfflineBrainCheck: ObservableObject {
  static let questions = [
    "what's the capital of Australia",
    "how many ounces are in a pound",
    "who wrote Pride and Prejudice",
    "what's the boiling point of water in Fahrenheit",
    "how many sides does a hexagon have",
    "what's 15 percent of 80",
    "what year did the Berlin Wall fall",
    "what's the tallest mountain in the world",
    "how do you say thank you in Spanish",
    "what's the difference between a stock and a bond",
  ]

  struct Outcome: Equatable {
    var answered: [String] = []
    /// Put off to the computer, by the words of the reply.
    var deferred: [String] = []
    /// No answer at all: declined, failed or empty.
    var failed: [String] = []

    var summary: String {
      let total = answered.count + deferred.count + failed.count
      var line = "\(answered.count) of \(total) answered"
      if !deferred.isEmpty { line += ". Put off: " + deferred.joined(separator: "; ") }
      if !failed.isEmpty { line += ". No answer: " + failed.joined(separator: "; ") }
      return line + "."
    }
  }

  @Published private(set) var result = ""
  @Published private(set) var running = false

  /// Pure, so it is unit tested with a fake model.
  static func outcome(of brain: OfflineBrain, questions: [String]? = nil) async -> Outcome {
    var outcome = Outcome()
    for question in questions ?? Self.questions {
      switch await brain.ask(question, id: "check") {
      case .answered: outcome.answered.append(question)
      case .deferred: outcome.deferred.append(question)
      case .nothing: outcome.failed.append(question)
      }
    }
    return outcome
  }

  func run(_ brain: OfflineBrain) async {
    guard !running else { return }
    running = true
    result = "Asking\u{2026}"
    let outcome = await Self.outcome(of: brain)
    result = outcome.summary
    running = false
    Log.info(
      "brain", "offline_check", "\(outcome.answered.count) of \(Self.questions.count) answered",
      ["deferred": outcome.deferred.joined(separator: "; "), "failed": outcome.failed.joined(separator: "; ")])
  }
}
