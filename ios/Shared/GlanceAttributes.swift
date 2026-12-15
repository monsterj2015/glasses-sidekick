import ActivityKit
import Foundation

/// What a glance shows on the Lock Screen (SPEC section 4, mode 10). This file is built into
/// both the app, which starts the Live Activity, and the widget extension, which draws it.
struct GlanceAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String
    var body: String
  }

  /// The card leaves the Lock Screen by itself after this long.
  static let shownFor: TimeInterval = 15 * 60

  /// A Live Activity's content must stay small (about 4 KB), so the text is cut to fit the card.
  static func state(title: String, body: String) -> ContentState {
    ContentState(title: cut(title, to: 60), body: cut(body, to: 300))
  }

  static func cut(_ text: String, to limit: Int) -> String {
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard clean.count > limit else { return clean }
    return String(clean.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
  }
}
