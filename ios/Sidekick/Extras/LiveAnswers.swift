import CoreLocation
import Foundation

/// Questions that need current information (SPEC section 3, "Live answers").
///
/// The PC decides how such a question is answered. The phone only needs to know three things:
/// whether a question needs the wearer's location (so it is sent then and at no other time),
/// whether the phone can answer by itself (the time and date here), and what to do when the PC
/// cannot be reached (weather and the time still work; anything else says so).
///
/// The word lists are the backend's, from `backend/sidekick/live.py`. Keep the two in step.
enum LiveRules {
  enum Kind: String { case time, weather, web }

  static let timeWords =
    #"\bwhat time is it\b|\bwhat(?:'s| is) the (?:time|date)\b|\bwhat day is it\b|"#
    + #"\bwhat(?:'s| is) today'?s date\b|\btime (?:is it )?in [a-z]|\bcurrent time\b"#
  static let weatherWords =
    #"\bweather\b|\bforecast\b|\btemperature\b|\b(?:rain|snow)(?:ing|y)?\b|\bumbrella\b|"#
    + #"\bhow (?:hot|cold|warm|windy|humid)\b|\bhumidity\b|\bsunny\b|\bwind(?:y| speed)\b|"#
    + #"\bdegrees outside\b|\bneed a (?:coat|jacket)\b"#
  static let webWords =
    #"\bnews\b|\bheadlines?\b|\bscores?\b|\bwho (?:won|is winning|'s winning)\b|"#
    + #"\b(?:opening|closing|business|store) hours\b|"#
    + #"\b(?:is|are) .{1,40}\bopen (?:now|today|right now)\b|"#
    + #"\bwhat time does .{1,40}\b(?:open|close)\b|\bnear (?:me|here)\b|\bnearby\b|\bnearest\b|"#
    + #"\b(?:stock|share) price\b|\bstock quote\b|\bmarket (?:quote|close|open)\b|"#
    + #"\b(?:trading at|exchange rate)\b|\bprice of\b|"#
    + #"\bhow (?:is|are) (?:the )?(?:markets?|nasdaq|dow|s&p|bitcoin|ethereum)\b|"#
    + #"\blatest (?:news|scores?|prices?|updates?|version|episode|results?|on)\b|"#
    + #"\b(?:happening|going on) (?:today|now|tonight|this week)\b|"#
    + #"\bwho is the current\b|\bwhen is the next\b|\blook (?:it )?up\b|"#
    + #"\bsearch (?:the web|online)\b"#
  static let hereWords = #"\bnear (?:me|here)\b|\bnearby\b|\bnearest\b|\baround here\b|\bclose to me\b"#
  static let placePattern =
    #"\b(?:in|for|at)\s+(?!the\s+(?:morning|afternoon|evening|next)\b)([A-Za-z][A-Za-z .,'-]{1,60}?)"#
    + #"(?:\s+(?:today|tomorrow|tonight|right now|now|on \w+|like|"#
    + #"this (?:week|weekend|morning|afternoon|evening)))*\s*[?.!]*$"#
  static let notPlaces: Set<String> = ["celsius", "fahrenheit", "degrees", "here", "my area", "my city", "town"]

  static func matches(_ pattern: String, _ text: String) -> Bool {
    text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
  }

  static func kind(_ transcript: String) -> Kind? {
    if matches(weatherWords, transcript) { return .weather }
    if matches(timeWords, transcript) { return .time }
    if matches(webWords, transcript) { return .web }
    return nil
  }

  /// The place named at the end of a question: "weather in Austin tomorrow" gives "Austin".
  static func place(in transcript: String) -> String? {
    let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let regex = try? NSRegularExpression(pattern: placePattern, options: [.caseInsensitive]),
      let found = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let range = Range(found.range(at: 1), in: text)
    else { return nil }
    let place = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: " .,'-"))
    return place.isEmpty || notPlaces.contains(place.lowercased()) || !isPlace(place) ? nil : place
  }

  static let leadingWords: Set<String> = ["the", "this", "a", "an", "next", "later", "my"]
  static let notPlaceWords: Set<String> = [
    "today", "tomorrow", "tonight", "now", "later", "morning", "afternoon", "evening", "night", "weekend",
    "week", "month", "hour", "hours", "minute", "minutes", "day", "days", "bit", "while", "moment", "monday",
    "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "work", "home", "school", "lunch",
    "dinner", "breakfast", "few", "couple", "rest", "sure", "real", "me", "us",
  ]

  /// False for a time or an everyday spot standing where a place name could ("tomorrow",
  /// "an hour", "the weekend", "work"). The same rule as `is_place` on the backend.
  static func isPlace(_ words: String) -> Bool {
    var rest = words.lowercased()
      .components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted)
      .filter { !$0.isEmpty }
    while let first = rest.first, leadingWords.contains(first) { rest.removeFirst() }
    guard let first = rest.first else { return false }
    return !notPlaceWords.contains(first)
  }

  /// A question that needs current information, as opposed to a command that only mentions
  /// the weather or the time. `mode` is what the backend's keyword rules would pick, or nil
  /// when no rule matches (or the rules are not downloaded yet).
  static func isLiveQuestion(_ transcript: String, mode: String?) -> Bool {
    kind(transcript) != nil && (mode ?? "live") == "live"
  }

  /// True if the question can only be answered with where the wearer is. A location is sent
  /// with such a question and with no other.
  static func needsLocation(_ transcript: String) -> Bool {
    if kind(transcript) == .weather { return place(in: transcript) == nil }
    return matches(hereWords, transcript)
  }

  /// A coordinate to a tenth of a degree: about 11 km, the size of a city.
  static func rounded(_ value: Double) -> Double { (value * 10).rounded() / 10 }

  /// The time and date here, in Central time like every time shown (Clock).
  static func localTime(_ now: Date = Date(), zone: TimeZone = Clock.zone, locale: Locale = Locale(identifier: "en_US"))
    -> String
  {
    let format = DateFormatter()
    format.locale = locale
    format.timeZone = zone
    format.dateFormat = "h:mm a 'on' EEEE, MMMM d"
    return "It's \(format.string(from: now))."
  }

  static let pcNeeded =
    "That needs a live lookup through your PC, and I can't reach it right now. Weather and the time still work."
}

/// A weather forecast from Open-Meteo, a free service that needs no key. The phone asks it
/// directly only when the PC cannot be reached. https://open-meteo.com/en/docs
struct PhoneForecast: Decodable, Equatable {
  struct Current: Decodable, Equatable {
    var temperature_2m: Double?
    var weather_code: Int?
  }
  struct Daily: Decodable, Equatable {
    var weather_code: [Int?]?
    var temperature_2m_max: [Double?]?
    var temperature_2m_min: [Double?]?
    var precipitation_probability_max: [Double?]?
  }
  var utc_offset_seconds: Int?
  var current: Current?
  var daily: Daily?

  static let source = "Open-Meteo"

  static func sky(_ code: Int?) -> String {
    switch code ?? -1 {
    case 0: return "clear"
    case 1: return "mostly clear"
    case 2: return "partly cloudy"
    case 3: return "overcast"
    case 45, 48: return "foggy"
    case 51, 53, 55, 56, 57: return "drizzle"
    case 61: return "light rain"
    case 63, 66, 67: return "rain"
    case 65: return "heavy rain"
    case 71, 73, 75, 77, 85, 86: return "snow"
    case 80, 81, 82: return "showers"
    case 95, 96, 99: return "thunderstorms"
    default: return "mixed conditions"
    }
  }

  private func day(_ index: Int) -> (sky: String, high: Int, low: Int, rain: Int?)? {
    guard let daily, let highs = daily.temperature_2m_max, let lows = daily.temperature_2m_min,
      index < highs.count, index < lows.count, let high = highs[index], let low = lows[index]
    else { return nil }
    let codes = daily.weather_code ?? []
    let rains = daily.precipitation_probability_max ?? []
    let rain = index < rains.count ? rains[index].map { Int($0.rounded()) } : nil
    return (Self.sky(index < codes.count ? codes[index] : nil), Int(high.rounded()), Int(low.rounded()), rain)
  }

  /// What to say and show. `place` is a name, or nil for "where you are".
  func reply(for transcript: String, place: String?) -> LocalReply? {
    let spot = place.map { "in \($0)" } ?? "where you are"
    var speech: String
    if LiveRules.matches(#"\btomorrow\b"#, transcript), let next = day(1) {
      speech =
        "According to \(Self.source), tomorrow \(spot) will be \(next.sky), with a high of \(next.high) and a low of \(next.low)."
    } else if let now = current?.temperature_2m {
      speech = "According to \(Self.source), it's \(Int(now.rounded())) degrees and \(Self.sky(current?.weather_code)) \(spot)."
      if let today = day(0) { speech += " Today's high is \(today.high) and the low is \(today.low)." }
    } else {
      return nil
    }
    var lines = ["Weather \(spot) (Fahrenheit)", ""]
    for (index, name) in ["Today", "Tomorrow", "The day after"].enumerated() {
      guard let d = day(index) else { continue }
      let rain = d.rain.map { ", \($0)% chance of \(d.sky.contains("snow") ? "snow" : "rain")" } ?? ""
      lines.append("\(name): \(d.sky), high \(d.high), low \(d.low)\(rain)")
    }
    lines += ["", "Source: \(Self.source), asked by the phone because the PC is off.", "https://open-meteo.com/"]
    var reply = LocalReply(speech: speech, display: lines.joined(separator: "\n"))
    reply.route = "Open-Meteo (free), on the phone"
    return reply
  }

  /// The time at a place from its offset from UTC.
  func time(in place: String, now: Date = Date()) -> LocalReply? {
    guard let offset = utc_offset_seconds, abs(offset) <= 16 * 3600, let zone = TimeZone(secondsFromGMT: offset)
    else { return nil }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US")
    format.timeZone = zone
    format.dateFormat = "h:mm a"
    let clock = format.string(from: now)
    format.dateFormat = "EEEE, MMMM d"
    let said = "It's \(clock) in \(place), on \(format.string(from: now))."
    var reply = LocalReply(speech: said, display: said)
    reply.route = "Open-Meteo (free), on the phone"
    return reply
  }
}

/// The phone's own way to the free weather service, used only when the PC is off.
enum PhoneWeather {
  struct Places: Decodable {
    struct Place: Decodable {
      var name: String
      var admin1: String?
      var latitude: Double
      var longitude: Double
    }
    var results: [Place]?
  }

  /// Letters, spaces and a few marks only: the name comes from a web service and is spoken.
  static func clean(_ text: String) -> String {
    let kept = text.unicodeScalars.filter {
      CharacterSet.alphanumerics.contains($0) || " .'-".unicodeScalars.contains($0)
    }
    return String(String(String.UnicodeScalarView(kept)).prefix(40)).trimmingCharacters(in: .whitespaces)
  }

  private static func get<T: Decodable>(_ base: String, _ items: [URLQueryItem], as type: T.Type) async throws -> T {
    var parts = URLComponents(string: base)!
    parts.queryItems = items
    var request = URLRequest(url: parts.url!, timeoutInterval: 6)
    // Nothing that identifies the phone or its owner is sent.
    request.setValue("sidekick-app", forHTTPHeaderField: "User-Agent")
    let (data, _) = try await URLSession.shared.data(for: request)
    Outbound.shared.note(.weather)
    return try JSONDecoder().decode(type, from: data)
  }

  static func find(_ name: String) async throws -> (name: String, lat: Double, lon: Double)? {
    let found = try await get(
      "https://geocoding-api.open-meteo.com/v1/search",
      [
        URLQueryItem(name: "name", value: name), URLQueryItem(name: "count", value: "1"),
        URLQueryItem(name: "language", value: "en"), URLQueryItem(name: "format", value: "json"),
      ], as: Places.self)
    guard let top = found.results?.first else { return nil }
    let label = clean(top.name)
    return (label.isEmpty ? name : label, top.latitude, top.longitude)
  }

  static func forecast(lat: Double, lon: Double) async throws -> PhoneForecast {
    try await get(
      "https://api.open-meteo.com/v1/forecast",
      [
        URLQueryItem(name: "latitude", value: String(lat)), URLQueryItem(name: "longitude", value: String(lon)),
        URLQueryItem(name: "current", value: "temperature_2m,weather_code"),
        URLQueryItem(
          name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
        URLQueryItem(name: "timezone", value: "auto"), URLQueryItem(name: "forecast_days", value: "3"),
        URLQueryItem(name: "temperature_unit", value: "fahrenheit"),
      ], as: PhoneForecast.self)
  }
}

/// One rough location fix, to the nearest few kilometres, then stop. The result is rounded to
/// a tenth of a degree before it leaves this file, and it is never written anywhere.
@MainActor
final class CityLocation: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var waiting: CheckedContinuation<(lat: Double, lon: Double)?, Never>?

  /// Nil if location is switched off for Sidekick, or no fix came within a few seconds.
  func find() async -> (lat: Double, lon: Double)? {
    guard waiting == nil else { return nil }
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyKilometer
    let status = manager.authorizationStatus
    if status == .denied || status == .restricted { return nil }
    return await withCheckedContinuation { continuation in
      waiting = continuation
      if status == .notDetermined {
        // The first time, iOS asks. The wearer gets time to read and answer; the few seconds
        // allowed for a fix start only once they have said yes.
        manager.requestWhenInUseAuthorization()
        giveUp(after: Self.promptSeconds)
      } else {
        manager.requestLocation()
        giveUp(after: Self.fixSeconds)
      }
    }
  }

  static let fixSeconds = 4.0
  static let promptSeconds = 30.0
  private var timeout: Task<Void, Never>?

  private func giveUp(after seconds: Double) {
    timeout?.cancel()
    timeout = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
      guard !Task.isCancelled else { return }
      self?.finish(nil)
    }
  }

  private func finish(_ place: CLLocation?) {
    guard let continuation = waiting else { return }
    waiting = nil
    timeout?.cancel()
    // Ends a request that is still open, so its late answer cannot end the next question's.
    if place == nil { manager.stopUpdatingLocation() }
    continuation.resume(
      returning: place.map {
        (LiveRules.rounded($0.coordinate.latitude), LiveRules.rounded($0.coordinate.longitude))
      })
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let status = manager.authorizationStatus
    Task { @MainActor in
      guard self.waiting != nil else { return }
      switch status {
      case .authorizedWhenInUse, .authorizedAlways:
        self.manager.requestLocation()
        self.giveUp(after: Self.fixSeconds)
      case .denied, .restricted: self.finish(nil)
      default: break
      }
    }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let last = locations.last
    Task { @MainActor in self.finish(last) }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    Task { @MainActor in self.finish(nil) }
  }
}

/// Turns the web addresses in a reply into links that can be tapped. Only https addresses
/// become links, and nothing is ever opened without a tap.
enum Linkified {
  static func text(_ plain: String) -> AttributedString {
    var out = AttributedString(plain)
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
      return out
    }
    for match in detector.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
      guard let url = match.url, url.scheme == "https", let range = Range(match.range, in: plain),
        let lower = AttributedString.Index(range.lowerBound, within: out),
        let upper = AttributedString.Index(range.upperBound, within: out)
      else { continue }
      out[lower..<upper].link = url
    }
    return out
  }
}

extension PhoneWeather {
  /// A live question answered without the PC: the time from the phone's own clock, the weather
  /// straight from the weather service, with a city-sized location only.
  @MainActor
  static func answerWithoutPC(
    _ kind: LiveRules.Kind, _ command: PendingCommand, near cityLocation: CityLocation
  ) async -> LocalReply {
    let text = command.transcript
    let failed = LocalReply(
      speech: "I can't reach your PC or the weather service right now.",
      display: "Neither your PC nor the weather service could be reached.", ok: false)
    // Each ignored error here: whatever went wrong, the wearer hears the same "can't reach" answer.
    switch kind {
    case .web:
      return LocalReply(speech: LiveRules.pcNeeded, display: LiveRules.pcNeeded, ok: false)
    case .time:
      guard let name = LiveRules.place(in: text) else {
        let said = LiveRules.localTime()
        return LocalReply(speech: said, display: said, pieces: StockPhrases.timePieces())
      }
      guard let spot = try? await PhoneWeather.find(name),
        let forecast = try? await PhoneWeather.forecast(lat: spot.lat, lon: spot.lon),
        let reply = forecast.time(in: spot.name)
      else { return failed }
      return reply
    case .weather:
      var where_: (name: String?, lat: Double, lon: Double)?
      if let name = LiveRules.place(in: text) {
        if let spot = try? await PhoneWeather.find(name) { where_ = (spot.name, spot.lat, spot.lon) }
      } else if let lat = command.lat, let lon = command.lon {
        where_ = (nil, lat, lon)
      } else if let spot = await cityLocation.find() {
        where_ = (nil, spot.lat, spot.lon)
      } else {
        let said = "Tell me the place, or allow location for Sidekick in the iPhone's Settings."
        return LocalReply(speech: said, display: said, ok: false)
      }
      guard let spot = where_, let forecast = try? await PhoneWeather.forecast(lat: spot.lat, lon: spot.lon),
        let reply = forecast.reply(for: text, place: spot.name)
      else { return failed }
      return reply
    }
  }
}
