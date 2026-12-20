import XCTest

@testable import Sidekick

/// Round B.3: the classifier for "when I see …" reminders loads only while one waits.
final class RoundB3Tests: XCTestCase {
  @MainActor
  func testTheClassifierIsNeverLoadedUnlessAThingReminderWaits() async {
    var calls = 0
    let spotter = ThingSpotter { _ in
      calls += 1
      return ["bowl"]
    }
    let none = await spotter.things(in: Data([1]), waiting: false)
    XCTAssertEqual(none, [])
    XCTAssertEqual(calls, 0, "no reminder waits: the model is not loaded")
    XCTAssertEqual(spotter.logData(waiting: false), ["image_classifier": "no"])

    let seen = await spotter.things(in: Data([1]), waiting: true)
    XCTAssertEqual(seen, ["bowl"])
    XCTAssertEqual(calls, 1)
    XCTAssertEqual(spotter.state, .inUse)
    XCTAssertNotNil(spotter.logData(waiting: true)["image_classifier_mb"], "its cost is logged")

    // The last reminder is done or deleted: not used again.
    XCTAssertEqual(spotter.logData(waiting: false)["image_classifier"], "stopped")
    _ = await spotter.things(in: Data([1]), waiting: false)
    XCTAssertEqual(calls, 1)
    // A new one waits: used again, and its first cost is kept.
    _ = await spotter.things(in: Data([1]), waiting: true)
    XCTAssertEqual(calls, 2)
    XCTAssertEqual(spotter.state, .inUse)
  }
}

/// Status > Phone test: the answers go to the PC's log, the note cut short.
final class PhoneTestTests: XCTestCase {
  @MainActor
  func testAnAnswerIsLoggedWithItsRoundStepAndNote() async {
    let test = PhoneTest(store: UserDefaults(suiteName: "phone_test_\(UUID().uuidString)")!)
    await test.load { PhoneTestPlan(round: "Round B.3", steps: [.init(n: 1, text: "a"), .init(n: 2, text: "b")]) }
    XCTAssertNil(test.problem)
    test.notes[2] = "  said it twice  "
    test.answer(2, .fail)
    test.answer(1, .pass)
    XCTAssertEqual(test.summary, "2 of 2 answered, 1 failed")
    XCTAssertEqual(
      PhoneTest.logData(round: "Round B.3", step: 2, answer: .fail, note: "  said it twice  "),
      ["round": "Round B.3", "step": "2", "result": "fail", "note": "said it twice"])
    let long = String(repeating: "x", count: 500)
    XCTAssertEqual(PhoneTest.logData(round: "r", step: 1, answer: .pass, note: long)["note"]?.count, PhoneTest.noteLimit)
  }

  @MainActor
  func testThePCUnreachableSaysSo() async {
    let test = PhoneTest(store: UserDefaults(suiteName: "phone_test_\(UUID().uuidString)")!)
    await test.load { throw URLError(.cannotConnectToHost) }
    XCTAssertNil(test.plan)
    XCTAssertEqual(test.problem, "Could not get the steps from the PC.")
    test.answer(1, .pass)
    XCTAssertTrue(test.answers.isEmpty, "no steps, nothing to answer")
  }
}
