import Foundation

/// Every time the app shows or says is US Central, 12-hour: "3:13 PM" (the Dec 19 phone test
/// asked for one clock everywhere). The one place times are formatted for people; the PC does
/// the same in `backend/sidekick/clock.py`. A time in another place ("what time is it in
/// Tokyo", `LiveRules.timeAt`) is the one exception and keeps its own zone. A guard test on the
/// PC (`test_times_are_central.py`) fails when a view formats a time any other way.
enum Clock {
  static let zone = TimeZone(identifier: "America/Chicago") ?? .current

  /// "3:13 PM".
  static func short(_ date: Date) -> String { shortFormat.string(from: date) }

  /// "Dec 19, 3:13 PM".
  static func dated(_ date: Date) -> String { datedFormat.string(from: date) }

  /// "3:13 PM" today, "Dec 19, 3:13 PM" on any other day (Central days).
  static func near(_ date: Date, now: Date = Date()) -> String {
    calendar.isDate(date, inSameDayAs: now) ? short(date) : dated(date)
  }

  /// The Gregorian calendar in Central time, for "today" and the hour of a time shown.
  static let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
  }()

  /// A formatter in Central time with a fixed English pattern, so a phone set to 24-hour time
  /// still reads "3:13 PM". Making one is costly; formatting with one is safe from any thread.
  static func formatter(_ pattern: String) -> DateFormatter {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.calendar = calendar
    format.timeZone = zone
    format.dateFormat = pattern
    return format
  }

  private static let shortFormat = formatter("h:mm a")
  private static let datedFormat = formatter("MMM d, h:mm a")
}
