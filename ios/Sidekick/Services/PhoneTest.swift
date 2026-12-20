import Foundation

/// The current round's phone-test steps, as the PC serves them from PHONE_TEST.md
/// (GET /v1/phone-test, fixtures/contract/phone_test.json).
struct PhoneTestPlan: Codable, Equatable {
  struct Step: Codable, Equatable, Identifiable {
    var n: Int
    var text: String
    var id: Int { n }
  }

  var round: String
  var steps: [Step]
}

/// Status > Phone test (Round B.3, Part B): each step gets Pass or Fail and a short note, and
/// each answer goes to the PC as a log line (source "phone_test"), where
/// `sidekick report --test` prints it. The PC's log is the record.
///
/// Round C: an answer is not an ordinary log line any more. Those wait in memory for the next
/// batch, and on Dec 19 only step 1 of 7 reached the PC (the PC stopped hearing from the phone
/// a few minutes in, and lines held in memory go when the app is closed). Each answer is now
/// sent at once on its own, kept on disk until the PC has it, and sent again when the screen
/// opens, with the next answer, or when the log batches reach the PC again; each step says
/// whether its answer is still waiting.
@MainActor
final class PhoneTest: ObservableObject {
  enum Answer: String { case pass, fail }

  static let noteLimit = 200
  typealias Send = ([LogEntry]) async throws -> Void

  @Published private(set) var plan: PhoneTestPlan?
  @Published private(set) var problem: String?
  @Published private(set) var answers: [Int: Answer] = [:]
  @Published var notes: [Int: String] = [:]
  /// Steps of this round whose answer the PC hasn't confirmed yet.
  @Published private(set) var waiting: Set<Int> = []

  private let outbox: PhoneTestOutbox
  private var send: Send?
  /// The note each step's last answer carried, so a note finished after the tap is sent.
  private var sentNotes: [Int: String] = [:]
  private var watching: NSObjectProtocol?

  init(store: UserDefaults = .standard) {
    outbox = PhoneTestOutbox(store: store)
    // The logger's retry sends from its own outbox: each step follows the saved list, whoever
    // sent it (the review's catch: a step could say "Waiting" after the PC had its answer).
    watching = NotificationCenter.default.addObserver(
      forName: PhoneTestOutbox.changed, object: store, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.refreshWaiting() }
    }
  }

  deinit {
    if let watching { NotificationCenter.default.removeObserver(watching) }
  }

  func load(_ fetch: () async throws -> PhoneTestPlan, send: Send? = nil) async {
    self.send = send
    do {
      plan = try await fetch()
      problem = nil
    } catch {
      problem = "Could not get the steps from the PC."
      Log.warn("phone_test", "load_failed", error.localizedDescription)
    }
    refreshWaiting()
    await deliver()
  }

  func answer(_ step: Int, _ answer: Answer) {
    guard let plan else { return }
    answers[step] = answer
    let data = Self.logData(round: plan.round, step: step, answer: answer, note: notes[step])
    sentNotes[step] = data["note"] ?? ""
    outbox.add(LogEntry(ts: BackendClient.isoNow(), level: "info", source: "phone_test", event: "result", message: "", data: data))
    refreshWaiting()
    Task { await deliver() }
  }

  /// The note field was left (or Return pressed). On Dec 19 every note was empty on the PC:
  /// notes typed after Pass or Fail were never sent. A changed note on an answered step now
  /// goes as a newer answer, which is the one `report --test` shows.
  func noteDone(_ step: Int) {
    guard let answer = answers[step] else { return }
    let note = Self.logData(round: plan?.round ?? "", step: step, answer: answer, note: notes[step])["note"] ?? ""
    guard note != (sentNotes[step] ?? "") else { return }
    self.answer(step, answer)
  }

  /// Sends every answer still waiting, oldest first. A failure keeps them for the next try.
  func deliver() async {
    guard let send else { return }
    await outbox.deliver(send)
    refreshWaiting()
  }

  private func refreshWaiting() {
    guard let round = plan?.round else { return }
    waiting = Set(outbox.entries.filter { $0.data["round"] == round }.compactMap { $0.data["step"].flatMap(Int.init) })
  }

  /// The log line's data. The note is the one free text this sends: Collan types it for the
  /// test, and it is cut to `noteLimit` characters.
  static func logData(round: String, step: Int, answer: Answer, note: String?) -> [String: String] {
    let trimmed = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return ["round": round, "step": "\(step)", "result": answer.rawValue, "note": String(trimmed.prefix(noteLimit))]
  }

  var summary: String {
    guard let plan else { return "" }
    let failed = answers.values.filter { $0 == .fail }.count
    return "\(answers.count) of \(plan.steps.count) answered" + (failed > 0 ? ", \(failed) failed" : "")
  }
}

/// Phone-test answers the PC hasn't confirmed, kept in UserDefaults (a few short lines) so
/// closing the app doesn't lose them.
@MainActor
final class PhoneTestOutbox {
  static let key = "phone_test_outbox"
  /// Posted with the store as its object whenever the saved list changes.
  static let changed = Notification.Name("PhoneTestOutboxChanged")
  /// One send in flight per store, shared by the screen and the logger's retry.
  private static var sending: Set<ObjectIdentifier> = []

  private let store: UserDefaults

  init(store: UserDefaults = .standard) {
    self.store = store
  }

  var entries: [LogEntry] {
    guard let data = store.data(forKey: Self.key) else { return [] }
    do {
      return try JSONDecoder().decode([LogEntry].self, from: data)
    } catch {
      Log.warn("phone_test", "outbox_unreadable", error.localizedDescription)
      store.removeObject(forKey: Self.key)
      return []
    }
  }

  func add(_ entry: LogEntry) {
    save(entries + [entry])
  }

  func deliver(_ send: PhoneTest.Send) async {
    let lock = ObjectIdentifier(store)
    let batch = entries
    guard !batch.isEmpty, !Self.sending.contains(lock) else { return }
    Self.sending.insert(lock)
    defer { Self.sending.remove(lock) }
    do {
      try await send(batch)
      // By value: an answer tapped while this was on its way stays for the next send.
      save(entries.filter { !batch.contains($0) })
      Log.info("phone_test", "sent", "", ["answers": "\(batch.count)"])
    } catch BackendError.rejected(let status, _) {
      // The PC answered and said no: sending it again won't change that, and retrying after
      // every log batch would log this for ever.
      save(entries.filter { !batch.contains($0) })
      Log.warn("phone_test", "rejected", "", ["answers": "\(batch.count)", "status": "\(status)"])
    } catch {
      Log.warn("phone_test", "send_failed", error.localizedDescription, ["waiting": "\(batch.count)"])
    }
  }

  /// "Forget today" and "forget everything": the notes are free text, so they go too.
  func clear() {
    save([])
  }

  private func save(_ list: [LogEntry]) {
    defer { NotificationCenter.default.post(name: Self.changed, object: store) }
    if list.isEmpty {
      store.removeObject(forKey: Self.key)
      return
    }
    do {
      store.set(try JSONEncoder().encode(list), forKey: Self.key)
    } catch {
      Log.warn("phone_test", "outbox_unsaved", error.localizedDescription)
    }
  }
}
