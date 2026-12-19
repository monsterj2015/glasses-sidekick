import Foundation

/// GET /v1/brief/morning, as the PC sends it: a few sentences from saved data (what is due,
/// the shopping list, yesterday's saves, the month's spend) and one card. No model is called.
struct MorningBriefReply: Codable, Equatable {
  var speech: String
  var cards: [GlanceCard]
  var card_size: Int?
}

/// When the brief is said: once a day, in the morning, when the glasses are put on. Pure.
struct MorningBriefRule: Equatable {
  var firstHour = 5
  var lastHour = 12
  /// UI tests run at any hour of the day.
  var anyHour = false

  func due(now: Date, lastSaid: Date?, calendar: Calendar = .current) -> Bool {
    if let lastSaid, calendar.isDate(lastSaid, inSameDayAs: now) { return false }
    if anyHour { return true }
    let hour = calendar.component(.hour, from: now)
    return hour >= firstHour && hour < lastHour
  }
}

/// Brain 2.0, feature 6: asks the PC for the brief when the glasses go on, and remembers the
/// day it was said. The PC's own switch is SIDEKICK_MORNING_BRIEF; with it off the PC answers
/// 404 and the phone says nothing.
@MainActor
final class MorningBrief {
  nonisolated static let route = "Morning brief"
  private static let key = "brain.morningBrief.lastSaid"

  var rule: MorningBriefRule
  private let store: UserDefaults
  /// The PC said its switch is off: logged once per launch, not at every don.
  private var toldOff = false

  init(rule: MorningBriefRule = MorningBriefRule(), store: UserDefaults = .standard) {
    self.rule = rule
    self.store = store
  }

  var lastSaid: Date? { store.object(forKey: Self.key) as? Date }

  /// The brief to say now, or nil: not due, the PC's switch is off, or the PC could not be
  /// reached (tried again the next time the glasses go on; the day is marked only on success).
  func deliver(now: Date = Date(), fetch: () async throws -> MorningBriefReply) async -> MorningBriefReply? {
    guard rule.due(now: now, lastSaid: lastSaid) else { return nil }
    do {
      let reply = try await fetch()
      store.set(now, forKey: Self.key)
      // The log has the size of the brief, never its words.
      Log.info("brain", "morning_brief", "\(reply.speech.split(separator: " ").count) words")
      return reply
    } catch BackendError.rejected(404, _) {
      if !toldOff { Log.info("brain", "morning_brief_off", "SIDEKICK_MORNING_BRIEF is off on the PC") }
      toldOff = true
      return nil
    } catch {
      Log.warn("brain", "morning_brief_failed", error.localizedDescription)
      return nil
    }
  }

  /// What the reply shows on the phone: the card's lines, or the speech. Pure, so any thread.
  nonisolated static func display(_ reply: MorningBriefReply) -> String {
    let lines = reply.cards.first?.lines ?? []
    return lines.isEmpty ? reply.speech : lines.joined(separator: "\n")
  }
}
