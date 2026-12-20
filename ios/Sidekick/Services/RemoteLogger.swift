import Foundation

/// Groups a line that repeats: the first is logged, the repeats within a minute are counted,
/// and one more line with the count follows when something else is logged or the minute
/// is up. Pure, so it is unit tested.
struct RepeatGate: Equatable {
  static let window: TimeInterval = 60

  private(set) var key: String?
  private(set) var last = Date.distantPast

  /// Lines are the same only if everything matches, data included: two `controls/flags`
  /// lines with different switches are two lines (Round A.1 merged them, which hid that the
  /// glasses check had turned head gestures back off).
  static func key(_ level: String, _ source: String, _ event: String, _ message: String, _ data: [String: String]) -> String {
    let pairs = data.keys.sorted().map { "\($0)=\(data[$0] ?? "")" }.joined(separator: "&")
    return "\(level)|\(source)|\(event)|\(message)|\(pairs)"
  }
  private(set) var count = 0

  /// True when the line should be logged; false when it was counted as a repeat. `repeats`
  /// is the count owed for the line before, if this one is different.
  mutating func admit(_ key: String, now: Date) -> (log: Bool, repeats: Int) {
    if key == self.key, now.timeIntervalSince(last) < Self.window {
      count += 1
      last = now
      return (false, 0)
    }
    let owed = count
    self.key = key
    last = now
    count = 0
    return (true, owed)
  }

  /// The count owed once the minute is up, after which the same line logs afresh.
  mutating func expire(now: Date) -> Int {
    guard count > 0, now.timeIntervalSince(last) >= Self.window else { return 0 }
    let owed = count
    count = 0
    key = nil
    return owed
  }
}

/// Structured logs, sent to the backend in batches so the app can be debugged from the PC
/// (`python -m sidekick logs --follow`). Also kept in memory for the in-app log view.
@MainActor
final class RemoteLogger: ObservableObject {
  static let shared = RemoteLogger()

  @Published private(set) var recent: [LogEntry] = []
  private var unsent: [LogEntry] = []
  private var client: BackendClient?
  private var flushing = false
  private var timer: Timer?

  private var repeats = RepeatGate()
  /// The line being repeated, for the line that carries its count.
  private var repeated: LogEntry?

  private static let keepRecent = 200
  private static let keepUnsent = 1000

  /// Called once for each ERROR line that is logged; a repeat that is only counted does not
  /// call it. App health counts the errors of the last 24 hours with it.
  var onError: ((LogEntry) -> Void)?
  /// Called with the lines the PC has just taken. Lines are held in memory only, so App
  /// health keeps its own copy of a crash report until this says the PC has it.
  var onSent: (([LogEntry]) -> Void)?

  func configure(_ client: BackendClient?) {
    self.client = client
    timer?.invalidate()
    timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
      Task { @MainActor in await RemoteLogger.shared.flush() }
    }
  }

  func log(_ level: String, _ source: String, _ event: String, _ message: String = "", _ data: [String: String] = [:]) {
    let entry = LogEntry(
      ts: BackendClient.isoNow(), level: level, source: source, event: event, message: message, data: data)
    // The iPhone's system log gets the event only. The message can carry details that
    // "forget" must be able to remove, and nothing can be deleted from the system log.
    NSLog("[Sidekick] %@ %@/%@", level, source, event)
    // Only identical lines, data included, are merged.
    let gate = repeats.admit(RepeatGate.key(level, source, event, message, data), now: Date())
    emitRepeats(gate.repeats)
    guard gate.log else { return }
    repeated = entry
    keep(entry)
    if level == "error" { onError?(entry) }
  }

  /// One line for the repeats of the line before: the same line, with how many more times.
  private func emitRepeats(_ count: Int) {
    guard count > 0, var line = repeated else { return }
    line.ts = BackendClient.isoNow()
    line.data["repeated"] = "\(count)"
    line.message = line.message.isEmpty ? "repeated \(count) more times" : "\(line.message) (repeated \(count) more times)"
    keep(line)
  }

  private func keep(_ entry: LogEntry) {
    let level = entry.level
    recent.append(entry)
    if recent.count > Self.keepRecent { recent.removeFirst(recent.count - Self.keepRecent) }
    unsent.append(entry)
    if unsent.count > Self.keepUnsent { unsent.removeFirst(unsent.count - Self.keepUnsent) }
    if level == "error" || unsent.count >= 25 { Task { await flush() } }
  }

  /// "Forget that": drops the lines about these commands, sent or not. The backend deletes
  /// its copies itself.
  func forget(ids: Set<String>) {
    let about: (LogEntry) -> Bool = { entry in
      if ids.contains(entry.message) { return true }
      if let id = entry.data["id"] { return ids.contains(id) }
      return false
    }
    recent.removeAll(where: about)
    unsent.removeAll(where: about)
    // A line held back for its count must not come back after it was forgotten.
    if let held = repeated, about(held) {
      repeated = nil
      repeats = RepeatGate()
    }
  }

  /// "Forget today" and "forget everything": drops every line held on the phone.
  func forgetAll() {
    recent.removeAll()
    unsent.removeAll()
    PhoneTestOutbox().clear()
    repeated = nil
    repeats = RepeatGate()
  }

  func flush() async {
    emitRepeats(repeats.expire(now: Date()))
    guard let client, !flushing, !unsent.isEmpty else { return }
    flushing = true
    defer { flushing = false }
    let batch = Array(unsent.prefix(200))
    do {
      try await client.sendLogs(batch)
      // By value, not by position: a forget may have removed lines while this was being sent.
      unsent.removeAll { batch.contains($0) }
      onSent?(batch)
      // The PC is taking lines again: phone-test answers still waiting go too.
      await PhoneTestOutbox().deliver { try await client.sendLogs($0) }
    } catch {
      // Keep them for the next try. Not logged, or a dead backend would log about itself forever.
    }
  }
}

/// Short forms used all over the app.
@MainActor
enum Log {
  static func info(_ source: String, _ event: String, _ message: String = "", _ data: [String: String] = [:]) {
    RemoteLogger.shared.log("info", source, event, message, data)
  }

  /// Something expected that is still worth a look on the PC: the PC itself not reachable, a
  /// check step that only mock glasses can fail, iOS suspending the app. Not counted by App
  /// health, which counts errors (Round B: the count had stood for expected events).
  static func warn(_ source: String, _ event: String, _ message: String = "", _ data: [String: String] = [:]) {
    RemoteLogger.shared.log("warning", source, event, message, data)
  }

  static func error(_ source: String, _ event: String, _ message: String = "", _ data: [String: String] = [:]) {
    RemoteLogger.shared.log("error", source, event, message, data)
  }
}
