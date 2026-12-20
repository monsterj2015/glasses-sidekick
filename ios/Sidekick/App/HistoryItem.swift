import Foundation

/// One command and what became of it, for the list on the main screen.
struct HistoryItem: Identifiable, Equatable {
  /// `unsent`: it needed a live answer and the PC wasn't reachable for a minute. It is not sent
  /// by itself any more; the card has a Send button.
  enum State: String { case working, queued, done, failed, unsent }

  let id: String
  var transcript: String
  var state: State
  var speech = ""
  var display = ""
  var cost: Double?
  /// What answered: "Haiku 5.5", "No model (free)", "On the phone".
  var route: String?
  /// Why that model answered, from the PC's model policy ("reading a receipt").
  var routeReason: String?
  var photo: Data?
  /// When the command was given, which mode answered, whether something was saved, and how
  /// long the answer took. Shown on the reply card.
  var date = Date()
  var mode: String?
  var saved: Bool?
  var seconds: Double?
  /// "Where are my keys?": the saved photo that shows where they were.
  var photoID: String?
  /// Cards the reply can show on the Glance tab.
  var cards: [GlanceCard]?
  /// Autocorrect: "thank card → think hard" when the PC put a mishearing right.
  var heard: String?
  /// The command said again straight after, with the words put right.
  var correctedBy: String?

  /// A reply's cards on the Glance tab: its own glance cards, or, for "where are my keys?",
  /// the photo of the spot.
  var glanceDeck: GlanceDeck? {
    if let cards, !cards.isEmpty {
      return GlanceDeck(asked: transcript, speech: speech, cards: cards)
    }
    guard let photoID else { return nil }
    let card = GlanceCard(type: "image", title: "Last seen", body: speech, capture_id: photoID)
    return GlanceDeck(asked: transcript, speech: speech, cards: [card])
  }
}

extension HistoryItem {
  /// The route a PC reply took: what answered, and why that model.
  mutating func apply(route: CommandReply.Info.Route?) {
    self.route = route?.label
    routeReason = route?.reason.flatMap { $0.isEmpty ? nil : $0 }
  }
}
