import Contacts
import CoreLocation
import EventKit
import Foundation
import UIKit
import UserNotifications

/// Something the phone can do by itself, worked out from the words by keyword rules.
/// No model is asked (SPEC section 3, "Extras").
enum PhoneAction: Equatable {
  case timer(seconds: Int)
  /// A notification at this time of day, today or tomorrow.
  case alarm(hour: Int, minute: Int)
  case reminder(text: String, due: Date)
  case event(title: String, start: Date)
  case navigate(place: String)
  case whereAmI
  case call(who: String)
  case message(who: String, body: String)

  /// Calls and messages always wait for a tap on the phone.
  var needsTap: Bool {
    switch self {
    case .call, .message: return true
    default: return false
    }
  }
}

/// Turns words into a `PhoneAction`. Pure, so it is unit tested.
enum PhoneActionParser {
  private static let numbers: [String: Int] = [
    "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
    "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20,
    "thirty": 30, "forty": 40, "forty five": 45, "forty-five": 45, "fifty": 50, "sixty": 60, "ninety": 90,
  ]
  private static let amount =
    #"(\d+|an?|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty[ -]five|forty|fifty|sixty|ninety)"#
  private static let unit = #"(seconds?|secs?|minutes?|mins?|hours?|hrs?)"#
  private static let clock = #"(noon|midnight|\d{1,2}(?:[:.]\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?)"#

  /// The capture groups of the first match, or nil.
  static func groups(_ pattern: String, _ text: String) -> [String]? {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
    else { return nil }
    return (0..<match.numberOfRanges).map { index in
      Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
    }
  }

  static func number(_ word: String) -> Int? {
    let tidy = word.lowercased().trimmingCharacters(in: .whitespaces)
    return Int(tidy) ?? numbers[tidy]
  }

  /// "10 minutes" as seconds. "half an hour" and "an hour and a half" are understood too.
  static func seconds(_ text: String) -> Int? {
    let lower = text.lowercased()
    if lower.contains("half an hour") { return 1800 }
    guard let found = groups("\\b\(amount)\\s*\(unit)", lower), let count = number(found[1]) else { return nil }
    var total: Int
    switch found[2].prefix(1) {
    case "s": total = count
    case "m": total = count * 60
    default: total = count * 3600
    }
    if lower.contains("and a half") { total += found[2].hasPrefix("h") ? 1800 : (found[2].hasPrefix("m") ? 30 : 0) }
    return total > 0 ? total : nil
  }

  /// "7:30 am", "7 pm", "19:15", "noon" as hour and minute.
  static func time(_ text: String) -> (hour: Int, minute: Int)? {
    let lower = text.lowercased().replacingOccurrences(of: ".", with: "")
    if lower.contains("noon") { return (12, 0) }
    if lower.contains("midnight") { return (0, 0) }
    guard let found = groups(#"(\d{1,2})(?::?(\d{2}))?\s*(am|pm)?"#, lower), var hour = Int(found[1]) else {
      return nil
    }
    let minute = Int(found[2]) ?? 0
    switch found[3] {
    case "pm": if hour < 12 { hour += 12 }
    case "am": if hour == 12 { hour = 0 }
    default: break
    }
    guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
    return (hour, minute)
  }

  /// The next time the clock shows this, or that time tomorrow when the words say "tomorrow".
  static func date(hour: Int, minute: Int, tomorrow: Bool, now: Date, calendar: Calendar = .current) -> Date? {
    var parts = calendar.dateComponents([.year, .month, .day], from: now)
    parts.hour = hour
    parts.minute = minute
    guard var when = calendar.date(from: parts) else { return nil }
    if tomorrow || when <= now { when = calendar.date(byAdding: .day, value: 1, to: when) ?? when }
    return when
  }

  private static func tidy(_ text: String) -> String {
    text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,!?\"")))
  }

  static func parse(_ said: String, now: Date = Date(), calendar: Calendar = .current) -> PhoneAction? {
    let text = tidy(said)
    let lower = text.lowercased()

    if PhotoRules.matches(#"^(?:hey |ok |please )?where am i\b|^what(?:'s| is) my (?:location|address)\b"#, lower) {
      return .whereAmI
    }
    if lower.contains("timer"), !lower.contains("cancel"), let length = seconds(lower) {
      return .timer(seconds: length)
    }
    if let found = groups("\\b(?:set (?:an |the )?alarm|wake me(?: up)?)\\b.*?\\b(?:for|at)\\s+\(clock)", lower),
      let at = time(found[1])
    {
      return .alarm(hour: at.hour, minute: at.minute)
    }
    // A reminder with a clock time or "in 20 minutes" is the phone's. One with only a day
    // ("remind me to call the dentist tomorrow") stays with the backend's reminders.
    if let found = groups(#"^(?:please )?remind me (?:to |about |that )?(.+)$"#, text) {
      let rest = found[1]
      if let split = groups("^(.+?)\\s+in\\s+(\(amount)\\s*\(unit).*)$", rest), let length = seconds(split[2]) {
        return .reminder(text: tidy(split[1]), due: now.addingTimeInterval(TimeInterval(length)))
      }
      if let split = groups("^(.+?)\\s+(tomorrow\\s+)?at\\s+\(clock)(\\s+tomorrow)?$", rest), let at = time(split[3]),
        let due = date(
          hour: at.hour, minute: at.minute, tomorrow: !split[2].isEmpty || !split[4].isEmpty, now: now,
          calendar: calendar)
      {
        return .reminder(text: tidy(split[1]), due: due)
      }
      return nil
    }
    if let found = groups(
      "^(?:please )?(?:add|put|schedule)\\s+(.+?)\\s+(?:to|on|in) my calendar\\s*(?:for\\s+)?(tomorrow\\s+)?(?:at\\s+)?\(clock)(\\s+tomorrow)?$",
      text), let at = time(found[3]),
      let start = date(
        hour: at.hour, minute: at.minute, tomorrow: !found[2].isEmpty || !found[4].isEmpty, now: now,
        calendar: calendar)
    {
      return .event(title: tidy(found[1]), start: start)
    }
    if let found = groups(
      #"^(?:please )?(?:navigate|directions|get directions|take me|drive me)\s+to\s+(.+)$"#, text)
    {
      return .navigate(place: tidy(found[1]))
    }
    if let found = groups(
      #"^(?:please )?(?:send (?:a )?)?(?:text|message)(?: to)?\s+(.+?)\s*(?:saying|that says|:)\s+(.+)$"#, text)
    {
      return .message(who: tidy(found[1]), body: tidy(found[2]))
    }
    if let found = groups(#"^(?:please )?(?:call|phone|ring|dial)\s+(.+)$"#, text) {
      let who = tidy(found[1])
      // "Call it a day" and the like are not phone calls.
      if ["it", "this", "that", "me"].contains(where: { who.lowercased() == $0 || who.lowercased().hasPrefix("\($0) ") }) {
        return nil
      }
      return .call(who: who)
    }
    return nil
  }

  /// Only digits and a leading plus: what a `tel:` link needs. Nil if `who` is not a number.
  static func dialable(_ who: String) -> String? {
    let kept = who.filter { $0.isNumber || $0 == "+" }
    let others = who.filter { !$0.isNumber && !" +-().".contains($0) }
    return others.isEmpty && kept.filter(\.isNumber).count >= 3 ? kept : nil
  }

  static func spoken(_ seconds: Int) -> String {
    if seconds % 3600 == 0 { return seconds == 3600 ? "1 hour" : "\(seconds / 3600) hours" }
    if seconds % 60 == 0 { return seconds == 60 ? "1 minute" : "\(seconds / 60) minutes" }
    if seconds > 60 { return "\(seconds / 60) min \(seconds % 60) s" }
    return seconds == 1 ? "1 second" : "\(seconds) seconds"
  }
}

/// A call or message that is waiting for a tap on the phone.
struct PendingTap: Equatable, Identifiable {
  let id = UUID()
  /// On the button, such as "Call Sam".
  var title: String
  /// Under it: the number, or the message text.
  var detail: String
  var url: URL

  static func == (a: PendingTap, b: PendingTap) -> Bool { a.id == b.id }
}

/// Shows notifications for timers and alarms while the app is on screen too.
private final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .sound, .list])
  }
}

/// One location fix, then stop.
private final class LocationOnce: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var done: ((CLLocation?, String?) -> Void)?

  func find(_ done: @escaping (CLLocation?, String?) -> Void) {
    self.done = done
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    switch manager.authorizationStatus {
    case .notDetermined: manager.requestWhenInUseAuthorization()
    case .denied, .restricted: finish(nil, "Location access is off. Turn it on in Settings > Sidekick.")
    default: manager.requestLocation()
    }
  }

  private func finish(_ place: CLLocation?, _ why: String?) {
    let call = done
    done = nil
    call?(place, why)
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    guard done != nil else { return }
    switch manager.authorizationStatus {
    case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
    case .denied, .restricted: finish(nil, "Location access is off. Turn it on in Settings > Sidekick.")
    default: break
    }
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    finish(locations.last, nil)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    finish(nil, "I couldn't get a location fix. \(error.localizedDescription)")
  }
}

/// Carries out a `PhoneAction` with iOS's own frameworks. None of these need a paid
/// developer account: local notifications, EventKit, Contacts, Core Location and URL links.
@MainActor
final class PhoneActionRunner {
  private let presenter = NotificationPresenter()
  private let locator = LocationOnce()
  private let store = EKEventStore()

  init() {
    UNUserNotificationCenter.current().delegate = presenter
  }

  private func failed(_ text: String) -> LocalReply {
    LocalReply(speech: text, display: text, ok: false)
  }

  private func clock(_ date: Date) -> String {
    let format = DateFormatter()
    format.dateStyle = Calendar.current.isDateInToday(date) ? .none : .medium
    format.timeStyle = .short
    format.doesRelativeDateFormatting = true
    return format.string(from: date)
  }

  /// Does the action. For a call or message it only prepares it: the second value is what
  /// the wearer must tap on the phone.
  func run(_ action: PhoneAction) async -> (LocalReply, PendingTap?) {
    switch action {
    case .timer(let seconds):
      let length = PhoneActionParser.spoken(seconds)
      return (await notify(title: "Timer done", body: "Your \(length) timer.", after: TimeInterval(seconds), at: nil,
        said: "Timer set for \(length)."), nil)
    case .alarm(let hour, let minute):
      var at = DateComponents()
      at.hour = hour
      at.minute = minute
      let when = PhoneActionParser.date(hour: hour, minute: minute, tomorrow: false, now: Date()) ?? Date()
      return (await notify(title: "Alarm", body: "It's \(clock(when)).", after: nil, at: at,
        said: "Alarm set for \(clock(when))."), nil)
    case .reminder(let text, let due):
      return (await remind(text, due), nil)
    case .event(let title, let start):
      return (await addEvent(title, start), nil)
    case .navigate(let place):
      return await navigate(place)
    case .whereAmI:
      return (await whereAmI(), nil)
    case .call(let who):
      return await call(who)
    case .message(let who, let body):
      return await message(who, body)
    }
  }

  private func notify(title: String, body: String, after: TimeInterval?, at: DateComponents?, said: String) async
    -> LocalReply
  {
    let center = UNUserNotificationCenter.current()
    let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    guard allowed else { return failed("Notifications are off for Sidekick. Turn them on in the iPhone's Settings.") }
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = body
    content.sound = .default
    let trigger: UNNotificationTrigger
    if let at {
      trigger = UNCalendarNotificationTrigger(dateMatching: at, repeats: false)
    } else {
      trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, after ?? 1), repeats: false)
    }
    do {
      try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger))
    } catch {
      return failed("I couldn't set that. \(error.localizedDescription)")
    }
    // Said plainly: this is a notification, not the Clock app's timer or alarm.
    return LocalReply(
      speech: said,
      display: "\(said)\nYou'll get a notification with a sound. It is not a Clock alarm: it won't ring in Silent mode or through a Focus.")
  }

  private func remind(_ text: String, _ due: Date) async -> LocalReply {
    guard (try? await store.requestFullAccessToReminders()) == true else {
      return failed("Reminders access is off for Sidekick. Turn it on in the iPhone's Settings.")
    }
    guard let list = store.defaultCalendarForNewReminders() else {
      return failed("There is no default Reminders list on this phone.")
    }
    let reminder = EKReminder(eventStore: store)
    reminder.title = text.prefix(1).uppercased() + text.dropFirst()
    reminder.calendar = list
    reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
    reminder.addAlarm(EKAlarm(absoluteDate: due))
    do {
      try store.save(reminder, commit: true)
    } catch {
      return failed("I couldn't save the reminder. \(error.localizedDescription)")
    }
    let said = "I'll remind you \(clock(due)): \(text)."
    return LocalReply(speech: said, display: "\(said)\nSaved in the Reminders app.")
  }

  private func addEvent(_ title: String, _ start: Date) async -> LocalReply {
    guard (try? await store.requestWriteOnlyAccessToEvents()) == true else {
      return failed("Calendar access is off for Sidekick. Turn it on in the iPhone's Settings.")
    }
    guard let calendar = store.defaultCalendarForNewEvents else {
      return failed("There is no default calendar on this phone.")
    }
    let event = EKEvent(eventStore: store)
    event.title = title.prefix(1).uppercased() + title.dropFirst()
    event.startDate = start
    event.endDate = start.addingTimeInterval(3600)
    event.calendar = calendar
    do {
      try store.save(event, span: .thisEvent)
    } catch {
      return failed("I couldn't add the event. \(error.localizedDescription)")
    }
    let said = "Added to your calendar, \(clock(start)): \(title)."
    return LocalReply(speech: said, display: "\(said)\nOne hour long. Change it in the Calendar app.")
  }

  private func navigate(_ place: String) async -> (LocalReply, PendingTap?) {
    var link = URLComponents(string: "https://maps.apple.com/")
    link?.queryItems = [URLQueryItem(name: "daddr", value: place), URLQueryItem(name: "dirflg", value: "d")]
    guard let url = link?.url else { return (failed("I couldn't make directions to \(place)."), nil) }
    // iOS only lets an app open another app while it is on screen.
    if UIApplication.shared.applicationState == .active, await UIApplication.shared.open(url) {
      return (LocalReply(speech: "Opening directions to \(place).", display: "Directions to \(place), in Maps."), nil)
    }
    let said = "Directions to \(place) are ready. Tap on your phone to open Maps."
    return (LocalReply(speech: said, display: said), PendingTap(title: "Open Maps", detail: place, url: url))
  }

  private func whereAmI() async -> LocalReply {
    let (place, why): (CLLocation?, String?) = await withCheckedContinuation { waiting in
      locator.find { place, why in waiting.resume(returning: (place, why)) }
    }
    guard let place else { return failed(why ?? "I couldn't get a location fix.") }
    let marks = try? await CLGeocoder().reverseGeocodeLocation(place)
    // "Where am I" is the one place a position (not a city) goes to Apple: counted when it did.
    if marks != nil { Outbound.shared.note(.geocode) }
    let spot = marks?.first
    let street = [spot?.subThoroughfare, spot?.thoroughfare].compactMap { $0 }.joined(separator: " ")
    let parts = [street.isEmpty ? spot?.name : street, spot?.locality, spot?.administrativeArea].compactMap { $0 }
      .filter { !$0.isEmpty }
    let numbers = String(format: "%.5f, %.5f", place.coordinate.latitude, place.coordinate.longitude)
    guard !parts.isEmpty else {
      return LocalReply(speech: "I have your position but no address for it. It's on your phone.", display: numbers)
    }
    let address = parts.joined(separator: ", ")
    return LocalReply(
      speech: "You're near \(address).",
      display: "\(address)\n\(numbers) (within about \(Int(max(place.horizontalAccuracy, 0))) m)")
  }

  /// A name and one phone number from Contacts, or a typed number as it is.
  private func number(for who: String) async -> (name: String, number: String)? {
    if let digits = PhoneActionParser.dialable(who) { return (who, digits) }
    let contacts = CNContactStore()
    guard (try? await contacts.requestAccess(for: .contacts)) == true else { return nil }
    let keys: [CNKeyDescriptor] = [
      CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor,
      CNContactPhoneNumbersKey as CNKeyDescriptor,
    ]
    let found =
      (try? contacts.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: who), keysToFetch: keys))
      ?? []
    for person in found {
      guard let phone = person.phoneNumbers.first?.value.stringValue,
        let digits = PhoneActionParser.dialable(phone)
      else { continue }
      let name = [person.givenName, person.familyName].filter { !$0.isEmpty }.joined(separator: " ")
      return (name.isEmpty ? who : name, digits)
    }
    return nil
  }

  private func call(_ who: String) async -> (LocalReply, PendingTap?) {
    guard let found = await number(for: who), let url = URL(string: "tel:\(found.number)") else {
      return (failed("I couldn't find a phone number for \(who) in your contacts."), nil)
    }
    let said = "Ready to call \(found.name). Tap Call on your phone to confirm."
    return (
      LocalReply(speech: said, display: said),
      PendingTap(title: "Call \(found.name)", detail: found.number, url: url)
    )
  }

  private func message(_ who: String, _ body: String) async -> (LocalReply, PendingTap?) {
    var link = URLComponents()
    link.scheme = "sms"
    guard let found = await number(for: who) else {
      return (failed("I couldn't find a phone number for \(who) in your contacts."), nil)
    }
    link.path = found.number
    link.queryItems = [URLQueryItem(name: "body", value: body)]
    guard let url = link.url else { return (failed("I couldn't prepare that message."), nil) }
    // The tap opens Messages with the text filled in. It is sent only when Send is pressed there.
    let said = "Message to \(found.name) is ready. Tap on your phone to open it, then press Send."
    return (
      LocalReply(speech: said, display: "\(said)\n\n\"\(body)\""),
      PendingTap(title: "Message \(found.name)", detail: body, url: url)
    )
  }
}
