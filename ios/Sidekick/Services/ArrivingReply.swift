import Foundation

/// The reply that is arriving, sentence by sentence, and what a "think hard" is working on
/// until its answer starts. In memory only.
struct ArrivingReply {
  /// Kept so "repeat" can say them again.
  private(set) var pieces: [Speaker.Piece] = []
  /// Shown on the card and under the lens; never spoken, saved or logged.
  private(set) var title = ""

  var isEmpty: Bool { pieces.isEmpty }
  /// The words so far, for the card.
  var text: String { pieces.map(\.text).joined(separator: " ") }

  mutating func working(on title: String) { self.title = title }

  /// The next sentence is in, so the title has done its job.
  mutating func hear(_ sentence: StreamEvent.Sentence) {
    title = ""
    pieces.append(Speaker.Piece(wav: sentence.audio?.wav, text: sentence.text, lang: sentence.lang))
  }
}
