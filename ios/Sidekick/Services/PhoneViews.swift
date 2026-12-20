import Foundation

/// One card of a glance deck, as the backend sends it. Laid out for a 600 by 600 display.
struct GlanceCard: Codable, Equatable, Identifiable {
  var type: String
  var title: String
  var body: String?
  var items: [String]?
  var capture_id: String?
  var query: String?
  var seconds: Int?
  // The "now" card.
  var time: String?
  var ampm: String?
  var date: String?
  var hour: Int?
  var reminder: String?
  var reminder_due: String?
  var spend_today_usd: Double?
  var budget_percent: Double?
  // The morning brief's card.
  var lines: [String]?
  // The Visual Coach's cube: all 54 squares' colours (nil where not scanned yet), in the PC's
  // order (top, right, front, bottom, left, back; nine each, row by row), and the unsure ones.
  var stickers: [String?]?
  var unsure: [Int]?

  var id: String { "\(type)|\(title)|\(body ?? "")|\((items ?? []).joined(separator: ","))" }
}

/// What the Glance tab is showing: what was asked, what was said, and the cards.
struct GlanceDeck: Equatable {
  var asked: String
  var speech: String
  var cards: [GlanceCard]
  /// When the deck arrived. A timer card counts from here.
  var started = Date()

  /// Replies whose cards open the Glance tab by themselves: "show me" and the Visual Coach's
  /// diagrams. Any other reply's cards wait for a tap on its card.
  static func opensItself(mode: String?) -> Bool {
    mode == "glance" || mode == "coach"
  }

  /// The same deck with new words and cards (a cube square fixed); nil when there are no cards.
  func replacing(speech: String, cards: [GlanceCard]) -> GlanceDeck? {
    guard !cards.isEmpty else { return nil }
    var next = self
    next.speech = speech
    next.cards = cards
    return next
  }
}

/// POST /v1/coach/sticker's answer: what to show after a square was fixed.
struct StickerFixReply: Decodable, Equatable {
  var speech: String
  var cards: [GlanceCard]
}

struct NowDeck: Decodable, Equatable {
  var speech: String
  var cards: [GlanceCard]
}

/// GET /v1/brain/timeline: the things saved on purpose, by day.
struct BrainTimeline: Decodable, Equatable {
  struct Item: Decodable, Equatable, Identifiable {
    var id: String
    var mode: String
    var headline: String
    var detail: String
    var time: String
    var display: String
    var has_image: Bool
    /// "Receipt", "Spot", "Note"...
    var kind: String?
    /// False for a command that stored nothing ("That doesn't look like a receipt").
    var saved: Bool?
    /// How many times the same thing was saved that day; shown once.
    var repeats: Int?
    /// Every command folded into this row, newest first.
    var ids: [String]?

    var isSaved: Bool { saved ?? true }
    var allIDs: [String] { ids ?? [id] }
  }
  struct Day: Decodable, Equatable, Identifiable {
    var date: String
    var label: String
    var items: [Item]
    /// How many of the items were really saved. Absent from an older backend.
    var saved: Int?
    var id: String { date }

    var savedCount: Int { saved ?? items.filter(\.isSaved).count }
  }
  struct WeekDay: Decodable, Equatable, Identifiable {
    var date: String
    var letter: String
    var count: Int
    var id: String { date }
  }
  var days: [Day]
  var week: [WeekDay]

  var isEmpty: Bool { days.allSatisfy { $0.items.isEmpty } }
  var savedThisWeek: Int { week.reduce(0) { $0 + $1.count } }
}

/// GET /v1/brain/reminders.
struct BrainReminders: Codable, Equatable {
  struct Reminder: Codable, Equatable, Identifiable {
    var id: Int
    /// A short title ("Return the Best Buy headphones").
    var text: String
    /// Why it matters, for the line under the title. Older PCs and reminders of my own have none.
    var why: String?
    var due: String?
    var due_words: String?
    var days_left: Int?
    /// Found by the nightly review, as opposed to asked for.
    var found: Bool
    var done: Bool
    /// Caught in a saved note by the commitment catcher (Brain 2.0), and the person it was
    /// made to, as the wearer said the name. Older PCs send neither.
    var promise: Bool?
    var who: String?
    /// When, and in what words, it was made ("You said that today at 12:03 PM, to Priya:
    /// “…”."); story reminders (Brain 2.0), nil when the PC's switch is off or on an older PC.
    var story: String?
    /// "Next time at Costco" while a trigger is still waiting (Brain 2.0); nil otherwise.
    var trigger: String?

    /// "Promise to Priya", "Promise", or nothing for an ordinary reminder.
    var promiseLabel: String? {
      guard promise == true else { return nil }
      if let who, !who.isEmpty { return "Promise to \(who)" }
      return "Promise"
    }
  }
  var open: [Reminder]
  var done: [Reminder]
  /// When the nightly review last finished ("today at 3:02 AM"), if it ever has.
  var reviewed: String?

  /// What the nightly review found and is still open: the "You might have missed" card.
  var headsUp: [Reminder] { open.filter(\.found) }

  enum Group: String, CaseIterable {
    case overdue = "Overdue"
    case soon = "Due soon"
    case later = "Later"
    case undated = "No date"
  }

  static func group(_ reminder: Reminder) -> Group {
    guard let left = reminder.days_left else { return .undated }
    if left < 0 { return .overdue }
    return left <= 7 ? .soon : .later
  }

  /// The line under a reminder's title: "Overdue · Dec 16" (amber) for a date that has passed,
  /// "Due Friday" otherwise (amber within three days). Nil with no date or once done.
  static func dueLine(_ reminder: Reminder) -> (text: String, warn: Bool)? {
    guard !reminder.done, let left = reminder.days_left else { return nil }
    if left < 0 {
      let day = reminder.due.flatMap(Self.shortDay) ?? reminder.due_words ?? ""
      return (day.isEmpty ? "Overdue" : "Overdue \u{00B7} \(day)", true)
    }
    guard let words = reminder.due_words else { return nil }
    return ("Due \(words)", left <= 3)
  }

  /// "2026-12-16" -> "Dec 16", in the phone's language.
  static func shortDay(_ iso: String) -> String? {
    guard let date = isoDay.date(from: String(iso.prefix(10))) else { return nil }
    return date.formatted(.dateTime.month(.abbreviated).day())
  }

  /// One parser for every row. A formatter is costly to make; reading with one is safe.
  private static let isoDay: DateFormatter = {
    let parser = DateFormatter()
    parser.calendar = Calendar(identifier: .gregorian)
    parser.locale = Locale(identifier: "en_US_POSIX")
    parser.dateFormat = "yyyy-MM-dd"
    return parser
  }()

  func open(in group: Group) -> [Reminder] { open.filter { Self.group($0) == group } }
}

/// GET /v1/stats/days: spending and saved things per day, oldest first.
struct DayStats: Decodable, Equatable {
  struct Day: Decodable, Equatable, Identifiable {
    var date: String
    var spend_usd: Double
    var saved: Int
    var id: String { date }
  }
  var days: [Day]

  var peak: Day? { days.max { $0.spend_usd < $1.spend_usd }.flatMap { $0.spend_usd > 0 ? $0 : nil } }

  /// The points of the small chart, as fractions of its width and height (0,0 is top left).
  /// Straight segments between real values: nothing is smoothed.
  static func points(_ values: [Double]) -> [CGPoint] {
    guard values.count > 1, let top = values.max(), top > 0 else { return [] }
    return values.enumerated().map { index, value in
      CGPoint(x: Double(index) / Double(values.count - 1), y: 1 - value / top)
    }
  }

  /// "Dec 9" from "2026-12-09".
  static func shortDate(_ iso: String) -> String {
    let parse = DateFormatter()
    parse.locale = Locale(identifier: "en_US_POSIX")
    parse.dateFormat = "yyyy-MM-dd"
    guard let date = parse.date(from: iso) else { return iso }
    let show = DateFormatter()
    show.locale = Locale(identifier: "en_US")
    show.dateFormat = "MMM d"
    return show.string(from: date)
  }
}

/// How strongly a day's cell in the week strip is tinted, by how much was saved that day.
/// The number is always written in the cell too, so the tint is never the only sign.
enum WeekTint {
  static func level(_ count: Int) -> Double {
    switch count {
    case ..<1: return 0
    case 1: return 0.16
    case 2: return 0.28
    case 3: return 0.40
    case 4: return 0.68
    default: return 0.90
    }
  }
}
