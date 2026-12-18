import Foundation

/// The reply card shows the spoken headline once. The written reply is shown under it only
/// for what it adds: sentences that repeat the headline are left out, and nothing is shown
/// when nothing is left.
enum ReplyText {
  static func body(speech: String, display: String) -> String? {
    let said = words(speech)
    var lines: [String] = []
    for line in display.components(separatedBy: "\n") {
      let kept = sentences(line).filter { sentence in
        let these = words(sentence)
        return !these.isEmpty && !contains(said, these)
      }
      if !kept.isEmpty { lines.append(kept.joined(separator: " ")) }
    }
    let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    return body.isEmpty ? nil : body
  }

  /// Lower-case words, without punctuation: "It's 3:05." and "it's 3 05" match.
  static func words(_ text: String) -> [String] {
    text.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "'")
      .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
      .filter { !$0.isEmpty }
  }

  /// A line split after each full stop, question or exclamation mark followed by a space
  /// ("$4.99" stays whole).
  static func sentences(_ line: String) -> [String] {
    var out: [String] = []
    var current = ""
    let characters = Array(line)
    for (index, character) in characters.enumerated() {
      current.append(character)
      let atEnd = index + 1 == characters.count || characters[index + 1] == " "
      if ".!?".contains(character), atEnd {
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { out.append(trimmed) }
        current = ""
      }
    }
    let rest = current.trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty { out.append(rest) }
    return out
  }

  /// Whether `part` appears in `whole` as a run of words.
  static func contains(_ whole: [String], _ part: [String]) -> Bool {
    guard !part.isEmpty, part.count <= whole.count else { return false }
    for start in 0...(whole.count - part.count) where Array(whole[start..<(start + part.count)]) == part {
      return true
    }
    return false
  }
}
