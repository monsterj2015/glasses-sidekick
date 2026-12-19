import AVFoundation
import Speech
import UIKit
import UserNotifications

/// The rules of pocket mode: Sidekick used with the iPhone locked in a pocket (SPEC section 3).
/// Pure, so they are unit tested.
enum PocketRules {
  /// Under this phone battery level only the wake word is kept.
  static let lowBattery: Float = 0.20
  /// The other inputs come back once the battery is above this, so they do not flicker.
  static let recovered: Float = 0.25
  /// How often the upkeep runs.
  static let tick: TimeInterval = 5
  /// The command ends this long after the last new word.
  static let settle: TimeInterval = 1.2

  /// The words after the last "Sidekick" in what was heard. Nil when the wake word was not
  /// said, and empty when nothing has followed it yet. Speech before the wake word is dropped.
  static func command(in heard: String) -> String? {
    var last: Range<String.Index>?
    var from = heard.startIndex
    while let match = heard.range(
      of: #"\b(?:sidekicks?|side kick)\b"#, options: [.regularExpression, .caseInsensitive], range: from..<heard.endIndex)
    {
      last = match
      from = match.upperBound
    }
    guard let last else { return nil }
    return heard[last.upperBound...].trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
  }

  /// `battery` is 0 to 1, or negative when the phone does not report one.
  static func wakeWordOnly(battery: Float, already: Bool) -> Bool {
    guard battery >= 0 else { return false }
    return already ? battery < recovered : battery < lowBattery
  }

  /// Percent of the phone's battery used per hour, or nil when the stretch is too short to say.
  static func drainPerHour(from start: Float, to end: Float, seconds: TimeInterval) -> Double? {
    guard start >= 0, end >= 0, seconds >= 600 else { return nil }
    return Double(start - end) * 100 / (seconds / 3600)
  }

  /// The upkeep runs every few seconds. A much longer gap means iOS had suspended the app.
  static func wasSuspended(gap: TimeInterval) -> Bool { gap > tick * 4 }
}

/// How fast the phone's battery goes in pocket mode: one reading every ten minutes on
/// battery, measured from when pocket mode started or the charger was last unplugged.
/// Pure, so it is unit tested.
struct PocketDrainMeter {
  struct Reading: Equatable {
    var text: String
    var from: Int
    var to: Int
  }

  private var start: (level: Float, at: Date)?
  private var logged = Date.distantPast

  /// Starts the measurement again, from this level.
  mutating func reset(level: Float, now: Date) {
    start = (level, now)
  }

  /// A reading once ten minutes have passed on battery, otherwise nil. Charging starts the
  /// measurement again.
  mutating func take(level: Float, unplugged: Bool, now: Date) -> Reading? {
    guard unplugged, let start, start.level >= 0 else {
      reset(level: level, now: now)
      return nil
    }
    let seconds = now.timeIntervalSince(start.at)
    guard now.timeIntervalSince(logged) >= 600,
      let rate = PocketRules.drainPerHour(from: start.level, to: level, seconds: seconds)
    else { return nil }
    logged = now
    return Reading(
      text: String(format: "%.1f%% an hour over %d min", rate, Int(seconds / 60)),
      from: Int(start.level * 100), to: Int(level * 100))
  }
}

/// How the phone's audio is set up. In pocket mode the route is the glasses over Bluetooth
/// hands-free (HFP), and it is left alone once it is up so the microphone never drops out.
/// https://wearables.developer.meta.com/docs/develop/dat/microphones-and-speakers
enum AudioRoute {
  static var pocket = false
  /// The listener has the microphone (see Listening.swift). Like pocket mode it takes the
  /// glasses' microphone when they are connected, but it mixes with other audio, so music or
  /// a podcast keeps playing while Sidekick listens.
  static var listening = false

  static func apply(mode: AVAudioSession.Mode) throws {
    let session = AVAudioSession.sharedInstance()
    guard pocket || listening else {
      try session.setCategory(.playAndRecord, mode: mode, options: [.defaultToSpeaker, .duckOthers])
      try session.setActive(true)
      return
    }
    // `.allowBluetooth` is the older name of `.allowBluetoothHFP`; Meta's page allows either.
    let options: AVAudioSession.CategoryOptions =
      pocket ? [.allowBluetooth, .defaultToSpeaker] : [.allowBluetooth, .defaultToSpeaker, .mixWithOthers]
    if session.category != .playAndRecord || session.categoryOptions != options {
      try session.setCategory(.playAndRecord, mode: .default, options: options)
    }
    try session.setActive(true, options: .notifyOthersOnDeactivation)
    if let glasses = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
      try? session.setPreferredInput(glasses)
    }
  }

  /// The microphone in use, in plain words (only Meta's glasses are called glasses).
  static var text: String {
    let input = AVAudioSession.sharedInstance().currentRoute.inputs.first
    return DisplayNames.microphone(name: input?.portName, handsFree: input?.portType == .bluetoothHFP)
  }

  /// The same for the log: the port's own kind, not a guess from its name.
  static var raw: String {
    let input = AVAudioSession.sharedInstance().currentRoute.inputs.first
    return input.map { "\($0.portName) [\($0.portType.rawValue)]" } ?? "none"
  }
}

/// Sends a command's upload through a background URLSession, which iOS finishes even if it
/// suspends the app meanwhile.
/// https://developer.apple.com/documentation/foundation/downloading-files-in-the-background
final class PocketUploader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  static let shared = PocketUploader()
  static let identifier = "com.collan.sidekick.pocket-upload"

  private struct Waiting {
    var done: CheckedContinuation<(Data, Int), Error>
    var data = Data()
    var file: URL
  }

  private let lock = NSLock()
  private var waiting: [Int: Waiting] = [:]
  /// Given by iOS when it relaunches the app to hand over a finished upload.
  private var systemDone: (() -> Void)?

  private lazy var session: URLSession = {
    let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
    config.isDiscretionary = false
    config.sessionSendsLaunchEvents = true
    config.timeoutIntervalForResource = 120
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }()

  func adopt(_ completion: @escaping () -> Void) {
    lock.lock()
    systemDone = completion
    lock.unlock()
    _ = session
  }

  /// Uploads `body` and returns the reply and its status code. The body is written to a
  /// temporary file first (a background session only uploads files) and deleted afterwards.
  func upload(_ request: URLRequest, body: Data) async throws -> (Data, Int) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString)")
    try body.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
    var request = request
    request.httpBody = nil
    let ready = request
    return try await withCheckedThrowingContinuation { done in
      let task = session.uploadTask(with: ready, fromFile: file)
      lock.lock()
      waiting[task.taskIdentifier] = Waiting(done: done, file: file)
      lock.unlock()
      task.resume()
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    lock.lock()
    waiting[dataTask.taskIdentifier]?.data.append(data)
    lock.unlock()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    lock.lock()
    let entry = waiting.removeValue(forKey: task.taskIdentifier)
    lock.unlock()
    // An upload finished for a launch that is gone has nobody waiting. The command is still
    // in the offline queue, and the backend answers a repeated id without running it twice.
    guard let entry else { return }
    try? FileManager.default.removeItem(at: entry.file)
    if let error {
      entry.done.resume(throwing: error)
    } else {
      entry.done.resume(returning: (entry.data, (task.response as? HTTPURLResponse)?.statusCode ?? 0))
    }
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    lock.lock()
    let done = systemDone
    systemDone = nil
    lock.unlock()
    DispatchQueue.main.async { done?() }
  }
}

/// "Sidekick is listening" or "paused", where it can be seen without unlocking: a Live
/// Activity when the widget is installed, and otherwise a quiet notification.
@MainActor
final class PocketStatus {
  private let card = LockScreenCard()
  private var shown = ""
  private var shownAt = Date.distantPast
  private(set) var how = "not shown yet"

  func show(_ text: String) async {
    // The Live Activity goes stale after a while, so it is renewed even when unchanged.
    guard text != shown || Date().timeIntervalSince(shownAt) > 300 else { return }
    shown = text
    shownAt = Date()
    if await card.show(title: "Sidekick", body: text) == nil {
      how = "Live Activity"
      return
    }
    let center = UNUserNotificationCenter.current()
    guard (try? await center.requestAuthorization(options: [.alert])) == true else {
      how = "not shown: Live Activities and notifications are both off for Sidekick"
      return
    }
    let content = UNMutableNotificationContent()
    content.title = "Sidekick"
    content.body = text
    // The same identifier every time: the new note replaces the old one.
    try? await center.add(UNNotificationRequest(identifier: "pocket.status", content: content, trigger: nil))
    how = "notification"
  }

  func clear() async {
    shown = ""
    await card.clear()
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["pocket.status"])
  }
}
