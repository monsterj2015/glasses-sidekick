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
/// `sidekick report --test` prints it. Nothing is kept on the phone: the PC's log is the record.
@MainActor
final class PhoneTest: ObservableObject {
  enum Answer: String { case pass, fail }

  static let noteLimit = 200

  @Published private(set) var plan: PhoneTestPlan?
  @Published private(set) var problem: String?
  @Published private(set) var answers: [Int: Answer] = [:]
  @Published var notes: [Int: String] = [:]

  func load(_ fetch: () async throws -> PhoneTestPlan) async {
    do {
      plan = try await fetch()
      problem = nil
    } catch {
      problem = "Could not get the steps from the PC."
      Log.warn("phone_test", "load_failed", error.localizedDescription)
    }
  }

  func answer(_ step: Int, _ answer: Answer) {
    guard let plan else { return }
    answers[step] = answer
    Log.info("phone_test", "result", "", Self.logData(round: plan.round, step: step, answer: answer, note: notes[step]))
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
