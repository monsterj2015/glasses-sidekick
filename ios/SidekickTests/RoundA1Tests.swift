import XCTest

@testable import Sidekick

/// Round A.1: fragments, the microphone's retry schedule, grouped log lines and the reply
/// card's de-duplication. Pure logic; no microphone or model.
final class RoundA1Tests: XCTestCase {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  // MARK: - Fragments

  func testAWordOrTwoIsAFragmentUnlessItIsAShortCommand() {
    for fragment in ["game", "Or", "the", "okay then", "", "Sidekick", "  um  "] {
      XCTAssertTrue(ListeningRules.isFragment(fragment, awaitingAnswer: false), fragment)
    }
    for command in [
      "stop", "Pause.", "resume", "yes", "No", "next", "cancel", "save that", "Sidekick, save that",
      "Sidekick resume", "forget that", "where are my keys", "I left my keys on the desk",
    ] {
      XCTAssertFalse(ListeningRules.isFragment(command, awaitingAnswer: false), command)
    }
  }

  func testAnAnswerSidekickIsWaitingForIsNeverAFragment() {
    XCTAssertFalse(ListeningRules.isFragment("Paris", awaitingAnswer: true))
    XCTAssertTrue(ListeningRules.isFragment("Paris", awaitingAnswer: false))
  }

  // MARK: - Microphone retries

  func testTheMicrophoneIsRetriedAfterOneFiveFifteenThenEveryThirtySeconds() {
    var retry = MicRetry()
    XCTAssertTrue(retry.due(now: t0))
    var now = t0
    var waits: [TimeInterval] = []
    for attempt in 0..<6 {
      let first = retry.failed(now: now)
      XCTAssertEqual(first, attempt == 0, "Only the first failure of an outage is logged")
      let wait = retry.next.timeIntervalSince(now)
      waits.append(wait)
      XCTAssertFalse(retry.due(now: now.addingTimeInterval(wait - 0.5)))
      now = now.addingTimeInterval(wait)
      XCTAssertTrue(retry.due(now: now))
    }
    XCTAssertEqual(waits, [1, 5, 15, 30, 30, 30])
    let outage = retry.succeeded(now: now)
    XCTAssertEqual(outage?.tries, 6)
    XCTAssertEqual(outage?.seconds, 111)
    XCTAssertEqual(retry, MicRetry(), "A success starts afresh")
    XCTAssertNil(retry.succeeded(now: now), "No outage, nothing to log")
  }

  func testTheEndOfAnInterruptionRetriesAtOnce() {
    var retry = MicRetry()
    _ = retry.failed(now: t0)
    _ = retry.failed(now: t0.addingTimeInterval(1))
    XCTAssertFalse(retry.due(now: t0.addingTimeInterval(2)))
    retry.retryNow()
    XCTAssertTrue(retry.due(now: t0.addingTimeInterval(2)))
    _ = retry.failed(now: t0.addingTimeInterval(2))
    XCTAssertEqual(retry.next.timeIntervalSince(t0.addingTimeInterval(2)), 15, "The schedule carries on")
  }

  // MARK: - Grouped log lines

  func testARepeatedLineIsLoggedOnceThenCounted() {
    var gate = RepeatGate()
    XCTAssertEqual(gate.admit("a", now: t0).log, true)
    for second in 1...5 {
      let result = gate.admit("a", now: t0.addingTimeInterval(Double(second)))
      XCTAssertFalse(result.log)
      XCTAssertEqual(result.repeats, 0)
    }
    let next = gate.admit("b", now: t0.addingTimeInterval(6))
    XCTAssertTrue(next.log)
    XCTAssertEqual(next.repeats, 5, "The count for the line before is owed")
    XCTAssertEqual(gate.admit("b", now: t0.addingTimeInterval(7)).log, false)
    XCTAssertEqual(gate.expire(now: t0.addingTimeInterval(30)), 0, "Not yet a minute")
    XCTAssertEqual(gate.expire(now: t0.addingTimeInterval(70)), 1)
    XCTAssertEqual(gate.admit("b", now: t0.addingTimeInterval(71)).log, true, "After the minute it logs afresh")
  }

  func testTheSameLineAMinuteApartIsLoggedBothTimes() {
    var gate = RepeatGate()
    XCTAssertTrue(gate.admit("a", now: t0).log)
    XCTAssertTrue(gate.admit("a", now: t0.addingTimeInterval(61)).log)
  }

  // MARK: - Reply card

  func testTheBodyIsHiddenWhenItSaysWhatTheHeadlineSays() {
    XCTAssertNil(ReplyText.body(speech: "It's 3:05 PM.", display: "It's 3:05 PM."))
    XCTAssertNil(ReplyText.body(speech: "It's 3:05 PM.", display: "it's 3 05 pm"))
    XCTAssertNil(ReplyText.body(speech: "Saved. Your keys are on the desk.", display: "Your keys are on the desk."))
    XCTAssertNil(ReplyText.body(speech: "Done.", display: ""))
  }

  func testTheBodyKeepsOnlyWhatItAdds() {
    XCTAssertEqual(
      ReplyText.body(speech: "Logged $4.99 at the corner shop.", display: "Logged $4.99 at the corner shop. 3 items, paid by card."),
      "3 items, paid by card.")
    XCTAssertEqual(
      ReplyText.body(speech: "Two answers.", display: "Two answers.\n1. Paris\n2. Rome"),
      "1. Paris\n2. Rome")
    XCTAssertEqual(ReplyText.body(speech: "Here's the list.", display: "Milk, eggs, bread"), "Milk, eggs, bread")
  }

  // MARK: - Speed breakdown

  func testThePCsSplitAndTheSilenceWaitShowUnderACommand() {
    let record = LatencyRecord.make(
      id: "a", at: t0, kind: "wake word", marks: ["release": 0, "upload": 40, "first_byte": 1400, "first_audio": 1420],
      serverMs: 1200, leadMs: 1000, split: ["route": 0, "model": 900, "voice": 300])
    XCTAssertEqual(record?.pcLine, "end of speech 1.0 s; PC: pick 0.0 s, model 0.9 s, voice 0.3 s")
    XCTAssertEqual(record?.total, 2420)
    let plain = LatencyRecord.make(
      id: "b", at: t0, kind: "hold", marks: ["release": 0, "upload": 40, "first_byte": 900], serverMs: 700)
    XCTAssertNil(plain?.pcLine, "No split and no wait: no line")
  }
}
