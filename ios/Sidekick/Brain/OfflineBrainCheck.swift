import Foundation

/// Settings > Brain 2.0 > "Try the offline questions": runs plain general-knowledge questions
/// through the phone's model, each twice, and says how many it answered itself and whether any
/// came out differently the second time, so a change to the instructions can be checked on the
/// phone in a minute. Nothing leaves the phone; the log gets the counts and the questions put
/// off (fixed questions from this file, never the wearer's), never the answers.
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
    // Wordings of the Dec 19 phone test, where one was answered and the next was put off.
    "what is the capital of Australia",
    "tell me the capital city of Australia",
  ]

  /// Each question is asked this many times; with greedy sampling every try must match.
  static let tries = 2

  struct Outcome: Equatable {
    var answered: [String] = []
    /// Put off to the computer, by the words of the reply.
    var deferred: [String] = []
    /// No answer at all: declined, failed or empty.
    var failed: [String] = []
    /// Answered one way on one try and another way on another.
    var changed: [String] = []

    var summary: String {
      let total = answered.count + deferred.count + failed.count
      var line = "\(answered.count) of \(total) answered"
      if !deferred.isEmpty { line += ". Put off: " + deferred.joined(separator: "; ") }
      if !failed.isEmpty { line += ". No answer: " + failed.joined(separator: "; ") }
      if !changed.isEmpty { line += ". Different the second time: " + changed.joined(separator: "; ") }
      return line + "."
    }
  }

  /// Pure, so it is unit tested with a fake model. A question counts by its first try; any try
  /// that differs puts it under `changed` too.
  static func outcome(of brain: OfflineBrain, questions: [String]? = nil, tries: Int = OfflineBrainCheck.tries)
    async -> Outcome
  {
    var outcome = Outcome()
    for question in questions ?? Self.questions {
      var results: [OfflineBrain.Outcome] = []
      for _ in 0..<max(1, tries) { results.append(await brain.ask(question, id: "check")) }
      switch results[0] {
      case .answered: outcome.answered.append(question)
      case .deferred: outcome.deferred.append(question)
      case .nothing: outcome.failed.append(question)
      }
      if results.contains(where: { $0 != results[0] }) { outcome.changed.append(question) }
    }
    return outcome
  }

  @Published private(set) var result = ""
  @Published private(set) var running = false

  func run(_ brain: OfflineBrain) async {
    guard !running else { return }
    running = true
    result = "Asking\u{2026}"
    let outcome = await Self.outcome(of: brain)
    result = outcome.summary
    running = false
    Log.info(
      // The whole summary, so the PC's log and `sidekick report` name what was put off (Dec 19:
      // the log said only "10 of 12 answered").
      "brain", "offline_check", outcome.summary,
      [
        "deferred": outcome.deferred.joined(separator: "; "), "failed": outcome.failed.joined(separator: "; "),
        "changed": outcome.changed.joined(separator: "; "),
      ])
  }
}
