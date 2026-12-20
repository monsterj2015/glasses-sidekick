import Foundation

/// Brain 2.0, feature 7: a count of what left this phone, by kind and by where it went. The
/// Status tab shows it as the "What left my phone" card.
///
/// A thing is counted once it has left (the other side answered), not when it was tried, so
/// a command that waited in the queue while the PC was off is counted once.
///
/// Counts and sizes only: no words, no pictures, no places are kept here, so the ledger
/// itself is nothing to protect. It is fed at the few places the app sends anything (the
/// PC's client, direct mode, the weather lookup, the place search). Seven days are kept.
final class Outbound: @unchecked Sendable {
  enum Kind: String, CaseIterable, Codable {
    /// A command's words (and a saved note's transcript), to the PC.
    case words
    /// A command's photo, faces blurred first, to the PC.
    case photo
    /// A memory frame, faces blurred first, to the PC.
    case frame
    /// A city-level location sent with a question that needs it, to the PC.
    case location
    /// The app's log lines (events and sizes, no words), to the PC.
    case logs
    /// A line of text for the PC to turn into speech.
    case speech
    /// "Trigger N fired": the number only, to the PC.
    case trigger
    /// A question sent straight to Anthropic while the PC is off (direct mode).
    case direct
    /// A city name or rounded position, to the weather service, while the PC is off.
    case weather
    /// A place name and the area searched, to Apple Maps.
    case maps
    /// The phone's position, to Apple, for the address in "where am I".
    case geocode
    /// A cube square fixed on Glance: its number and colour, to the PC.
    case coachFix
  }

  struct Count: Codable, Equatable {
    var times = 0
    var bytes = 0
  }

  typealias Day = [String: Count]

  /// One row of the card.
  struct Line: Equatable, Identifiable {
    var id: String
    var title: String
    var to: String
    var today: String
    var week: String
  }

  static let shared = Outbound()
  static let daysKept = 7
  private static let key = "brain.outbound"

  private let lock = NSLock()
  private let store: UserDefaults
  private let now: () -> Date
  private var days: [String: Day]
  private var on = false

  init(store: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
    self.store = store
    self.now = now
    // A ledger that can't be read starts again from nothing: it holds counts, not content.
    days = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: Day].self, from: $0) } ?? [:]
  }

  /// The switch in Settings > Brain 2.0. Off: nothing is counted and nothing is kept.
  func turn(on wanted: Bool) {
    lock.lock()
    defer { lock.unlock() }
    on = wanted
    if !wanted {
      days = [:]
      store.removeObject(forKey: Self.key)
    }
  }

  /// Called where something is sent. Any thread.
  func note(_ kind: Kind, bytes: Int = 0, times: Int = 1) {
    lock.lock()
    defer { lock.unlock() }
    guard on, times > 0 else { return }
    let today = Self.dayKey(now())
    var day = days[today] ?? [:]
    var count = day[kind.rawValue] ?? Count()
    count.times += times
    count.bytes += max(0, bytes)
    day[kind.rawValue] = count
    days[today] = day
    for old in days.keys.sorted().dropLast(Self.daysKept) { days[old] = nil }
    // Ignored error: encoding a dictionary of numbers cannot fail, and a lost count is only a count.
    if let data = try? JSONEncoder().encode(days) { store.set(data, forKey: Self.key) }
  }

  func today() -> Day {
    lock.lock()
    defer { lock.unlock() }
    return days[Self.dayKey(now())] ?? [:]
  }

  /// The kept days added up, today included.
  func week() -> Day {
    lock.lock()
    defer { lock.unlock() }
    var sum: Day = [:]
    for day in days.values {
      for (kind, count) in day {
        var total = sum[kind] ?? Count()
        total.times += count.times
        total.bytes += count.bytes
        sum[kind] = total
      }
    }
    return sum
  }

  static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
  }

  /// "1.4 KB", "160 KB", "2.3 MB". Pure.
  static func size(_ bytes: Int) -> String {
    if bytes < 1_000 { return "\(bytes) bytes" }
    if bytes < 100_000 { return String(format: "%.1f KB", Double(bytes) / 1_000) }
    if bytes < 1_000_000 { return "\(bytes / 1_000) KB" }
    return String(format: "%.1f MB", Double(bytes) / 1_000_000)
  }

  private static let wording: [(Kind, String, String, Bool)] = [
    (.words, "Commands, as words", "your PC", true),
    (.photo, "Photos, faces blurred first", "your PC", true),
    (.frame, "Memory frames, faces blurred first", "your PC", true),
    (.location, "Location, rounded to the city", "your PC", false),
    (.speech, "Lines to say aloud", "your PC", true),
    (.trigger, "\u{201C}Next time\u{201D} reminders that fired (the number only)", "your PC", false),
    (.logs, "Log lines (events and sizes, no words)", "your PC", false),
    (.direct, "Questions while the PC was off", "Anthropic", true),
    (.weather, "Requests to the weather service while the PC was off", "Open-Meteo", false),
    (.maps, "Place searches for \u{201C}next time\u{201D} reminders", "Apple Maps", false),
    (.geocode, "Your position, for the address in \u{201C}where am I\u{201D}", "Apple", false),
    (.coachFix, "Cube squares fixed on Glance (a number and a colour)", "your PC", false),
  ]

  /// The card's rows: every kind, also those with nothing, so "0" is something you can see. Pure.
  static func lines(today: Day, week: Day) -> [Line] {
    func words(_ count: Count?, sized: Bool) -> String {
      guard let count, count.times > 0 else { return "0" }
      return sized ? "\(count.times) (\(size(count.bytes)))" : "\(count.times)"
    }
    var out: [Line] = []
    for row in wording {
      let kind = row.0.rawValue
      out.append(
        Line(
          id: kind, title: row.1, to: row.2, today: words(today[kind], sized: row.3),
          week: words(week[kind], sized: row.3)))
    }
    return out
  }
}
