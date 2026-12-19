import Foundation

/// Whether a command is a "think hard" question, which the PC's deep tier answers. The same
/// rule as the PC's (`backend/sidekick/modes/deep.py`, TRIGGERS): "think hard" anywhere, and
/// the recogniser's near-misses ("thank hard") only at the start. Only the lens uses it, to
/// show that the deep model is working; the PC still decides where the command goes.
enum ThinkHard {
  private static let hard = #"(?:\s+(?:really|very))?\s+hard(?:er)?\b"#
  /// "Thank card about ..." (Dec 19): "card" for "hard", only opening the command.
  private static let card = #"\s+card\b(?=\s+about\b|\s*[,:.?!]|\s*$)"#
  private static let patterns = [
    #"\bthink(?:ing)?"# + hard,
    #"^\W*(?:sidekick[,.]?\s+)?(?:thank|thing|things|thinks)"# + hard,
    #"^\W*(?:sidekick[,.]?\s+)?(?:think|thinking|thank|thing|things|thinks)"# + card,
  ]

  static func asked(_ text: String) -> Bool {
    patterns.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
  }
}
