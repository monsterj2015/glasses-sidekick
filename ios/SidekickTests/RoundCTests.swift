import XCTest

@testable import Sidekick

/// Round C fixes from the Part 0 phone test (Dec 19).
final class PhoneTestOutboxTests: XCTestCase {
  private struct Down: Error {}

  @MainActor
  private func fresh() -> UserDefaults {
    UserDefaults(suiteName: "phone_test_\(UUID().uuidString)")!
  }

  private let plan = PhoneTestPlan(round: "Round C", steps: (1...3).map { .init(n: $0, text: "step") })

  /// Dec 19: only step 1 of 7 reached the PC. An answer the PC doesn't take waits on disk, the
  /// step says so, and it goes with the next send that works.
  @MainActor
  func testAnAnswerThePCDidNotTakeWaitsAndIsSentLater() async {
    let store = fresh()
    var sent: [[LogEntry]] = []
    var up = false
    let test = PhoneTest(store: store)
    await test.load({ self.plan }, send: { batch in
      guard up else { throw Down() }
      sent.append(batch)
    })
    test.answer(2, .pass)
    await test.deliver()
    XCTAssertEqual(test.waiting, [2])
    XCTAssertTrue(sent.isEmpty)

    // The app is closed and opened again: the answer is still there.
    let again = PhoneTest(store: store)
    up = true
    await again.load({ self.plan }, send: { sent.append($0) })
    XCTAssertEqual(again.waiting, [])
    XCTAssertEqual(sent.count, 1)
    XCTAssertEqual(sent.first?.first?.data["step"], "2")
    XCTAssertEqual(sent.first?.first?.source, "phone_test")
    XCTAssertEqual(sent.first?.first?.event, "result")
    XCTAssertTrue(PhoneTestOutbox(store: store).entries.isEmpty, "Nothing is sent twice")
  }

  /// Each answer is sent on its own, not left for the next log batch.
  @MainActor
  func testEachAnswerIsSentAtOnce() async {
    var sent: [LogEntry] = []
    let test = PhoneTest(store: fresh())
    await test.load({ self.plan }, send: { sent += $0 })
    test.answer(1, .pass)
    await test.deliver()
    test.answer(3, .fail)
    await test.deliver()
    XCTAssertEqual(sent.map { $0.data["step"] }, ["1", "3"])
    XCTAssertEqual(test.waiting, [])
  }

  /// Dec 19 (fixes): every note arrived empty. A note typed after Fail is sent when the field
  /// is left, as a newer answer; leaving it unchanged sends nothing more.
  @MainActor
  func testANoteTypedAfterTheTapIsSent() async {
    var sent: [LogEntry] = []
    let test = PhoneTest(store: fresh())
    await test.load({ self.plan }, send: { sent += $0 })
    test.answer(2, .fail)
    await test.deliver()
    test.notes[2] = "  heard the parking answer  "
    test.noteDone(2)
    await test.deliver()
    test.noteDone(2)  // left again, nothing new
    await test.deliver()
    XCTAssertEqual(sent.map { $0.data["note"] }, ["", "heard the parking answer"])
    XCTAssertEqual(sent.last?.data["result"], "fail")
  }

  /// The logger's retry sends from its own outbox; the screen's steps follow.
  @MainActor
  func testAStepStopsWaitingWhenAnotherSendDeliversIt() async {
    let store = fresh()
    let test = PhoneTest(store: store)
    await test.load({ self.plan }, send: { _ in throw Down() })
    test.answer(1, .pass)
    await test.deliver()
    XCTAssertEqual(test.waiting, [1])
    await PhoneTestOutbox(store: store).deliver { _ in }
    XCTAssertEqual(test.waiting, [])
  }

  /// An answer the PC refuses is not sent again after every log batch.
  @MainActor
  func testAnAnswerThePCRejectsIsDroppedNotRetriedForever() async {
    let store = fresh()
    let outbox = PhoneTestOutbox(store: store)
    outbox.add(LogEntry(ts: "t", level: "info", source: "phone_test", event: "result", message: "", data: [:]))
    await outbox.deliver { _ in throw BackendError.rejected(422, "bad") }
    XCTAssertTrue(outbox.entries.isEmpty)
  }
}
