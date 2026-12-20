import Foundation

/// The lines the phone says on its own, kept as audio in the PC's voice so they sound the same
/// when the PC is off. The phone test of Dec 18: offline replies in the iPhone's own voice
/// sounded like another assistant. The time is said from pieces ("It's three", "oh five",
/// "PM.", "On Wednesday,", "December", "the sixteenth."), 123 short clips in all, so it too
/// comes in the PC's voice; anything not fixed falls back to the chosen phone voice.
enum StockPhrases {
  /// Every fixed line the app can say by itself.
  static let lines: [String] = [
    "On it",
    Outbox.spoken(.keep),
    Outbox.spoken(.expire),
    "Your PC isn't answering, so that didn't save.",
    "Paused.",
    "I'm listening again.",
    "I'm back.",
    "Your phone's battery is low, so I'm only listening for my name.",
    "Hang on, I'm still on the last one. Try again in a sec.",
    "Got the photo.",
    "That photo didn't save.",
    LiveRules.pcNeeded,
  ]

  private static let ones = [
    "", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven",
    "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
  ]
  private static let tens = ["", "", "twenty", "thirty", "forty", "fifty"]
  private static let ordinals = [
    "", "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth",
    "eleventh", "twelfth", "thirteenth", "fourteenth", "fifteenth", "sixteenth", "seventeenth",
    "eighteenth", "nineteenth",
  ]
  private static let weekdays = [
    "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
  ]
  private static let months = [
    "January", "February", "March", "April", "May", "June", "July", "August", "September",
    "October", "November", "December",
  ]

  /// 1 to 59 in words: "oh five" for the minutes under ten, "forty-five".
  static func minuteWords(_ minute: Int) -> String {
    if minute < 10 { return "oh \(ones[minute])" }
    if minute < 20 { return ones[minute] }
    return minute % 10 == 0 ? tens[minute / 10] : "\(tens[minute / 10])-\(ones[minute % 10])"
  }

  /// "the first" to "the thirty-first".
  static func dayWords(_ day: Int) -> String {
    if day < 20 { return "the \(ordinals[day])" }
    if day % 10 == 0 { return "the \(tens[day / 10].dropLast(1))ieth" }
    return "the \(tens[day / 10])-\(ordinals[day % 10])"
  }

  /// The time and date as pieces, each one a kept clip: the same words as `LiveRules.localTime`.
  static func timePieces(_ now: Date = Date(), zone: TimeZone = .current) -> [String] {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.hour, .minute, .weekday, .month, .day], from: now)
    let hour24 = parts.hour ?? 0
    let hour = hour24 % 12 == 0 ? 12 : hour24 % 12
    var pieces = ["It's \(ones[hour])"]
    if let minute = parts.minute, minute > 0 { pieces.append(minuteWords(minute)) }
    pieces.append(hour24 < 12 ? "AM." : "PM.")
    pieces.append("On \(weekdays[(parts.weekday ?? 1) - 1]),")
    pieces.append(months[(parts.month ?? 1) - 1])
    pieces.append(dayWords(parts.day ?? 1) + ".")
    return pieces
  }

  /// Every piece the time can need: 12 hours, 59 minutes, AM and PM, 7 days, 12 months, 31 dates.
  static let timeParts: [String] = makeTimeParts()

  private static func makeTimeParts() -> [String] {
    var parts: [String] = []
    for hour in 1...12 { parts.append("It's \(ones[hour])") }
    for minute in 1...59 { parts.append(minuteWords(minute)) }
    parts.append("AM.")
    parts.append("PM.")
    for day in weekdays { parts.append("On \(day),") }
    parts.append(contentsOf: months)
    for date in 1...31 { parts.append(dayWords(date) + ".") }
    return parts
  }

  /// Everything to keep, the lines first so they are there soonest.
  static var all: [String] { lines + timeParts }

  /// Fetches the audio still missing for `voice` from the PC, lines first. Stops at the first
  /// failure (the PC went away) and carries on at the next refresh. Called when the voices load,
  /// when the voice changes and whenever the PC answers a status check, so a PC that was off
  /// fills the gaps as soon as it is back. Each refresh asks the disk which clips are there
  /// (they are in Caches, which iOS may empty), so nothing is remembered in between. Returns
  /// how many clips were fetched.
  @MainActor @discardableResult
  static func refresh(voice: String, fetch: (String) async throws -> Data) async -> Int {
    guard !voice.isEmpty else { return 0 }
    var fetched = 0
    for phrase in all where !PhraseCache.has(phrase, voice: voice) {
      do {
        PhraseCache.store(try await fetch(phrase), text: phrase, voice: voice)
        fetched += 1
      } catch {
        Log.info("voice", "phrases_paused", "\(fetched) fetched, the PC stopped answering")
        return fetched
      }
    }
    if fetched > 0 { Log.info("voice", "phrases_kept", "\(fetched) clips in \(voice)") }
    return fetched
  }
}
