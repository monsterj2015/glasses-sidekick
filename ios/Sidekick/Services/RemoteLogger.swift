import Foundation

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

  private static let keepRecent = 200
  private static let keepUnsent = 1000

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
  }

  /// "Forget today" and "forget everything": drops every line held on the phone.
  func forgetAll() {
    recent.removeAll()
    unsent.removeAll()
  }

  func flush() async {
    guard let client, !flushing, !unsent.isEmpty else { return }
    flushing = true
    defer { flushing = false }
    let batch = Array(unsent.prefix(200))
    do {
      try await client.sendLogs(batch)
      // By value, not by position: a forget may have removed lines while this was being sent.
      unsent.removeAll { batch.contains($0) }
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

  static func error(_ source: String, _ event: String, _ message: String = "", _ data: [String: String] = [:]) {
    RemoteLogger.shared.log("error", source, event, message, data)
  }
}
