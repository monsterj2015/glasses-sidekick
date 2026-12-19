import XCTest

@testable import Sidekick

/// Brain 2.0 on the phone: the switches and the offline brain.
final class BrainTests: XCTestCase {
  // MARK: - Switches

  func testEveryBrainSwitchIsOffByDefault() {
    let store = UserDefaults(suiteName: "brain-\(UUID().uuidString)")!
    let flags = BrainFlags.load(from: store)
    XCTAssertEqual(flags, BrainFlags())
    XCTAssertFalse(flags.anyOn)
  }

  func testBrainSwitchesAreSavedAndCanBeSetAtLaunch() {
    let store = UserDefaults(suiteName: "brain-\(UUID().uuidString)")!
    var flags = BrainFlags()
    flags.offlineBrain = true
    flags.save(to: store)
    XCTAssertEqual(BrainFlags.load(from: store), flags)
    XCTAssertTrue(BrainFlags.load(from: store, launch: "offlineBrain").offlineBrain)
    XCTAssertFalse(BrainFlags.load(from: store, launch: "chips").offlineBrain)
  }

  // MARK: - What the offline brain takes

  func testTheOfflineBrainTakesPlainQuestionsOnly() {
    XCTAssertTrue(OfflineBrain.takes("what's the capital of France", mode: nil, hasPhoto: false))
    XCTAssertTrue(OfflineBrain.takes("how many ounces in a cup", mode: "ask", hasPhoto: false))
    // A receipt or a reminder must be saved by the PC.
    XCTAssertFalse(OfflineBrain.takes("log this receipt", mode: "receipt", hasPhoto: false))
    XCTAssertFalse(OfflineBrain.takes("remind me to call the dentist", mode: "remind", hasPhoto: false))
    // A question about what is in view needs eyes the text-only model doesn't have.
    XCTAssertFalse(OfflineBrain.takes("what is this", mode: nil, hasPhoto: true))
    XCTAssertFalse(OfflineBrain.takes("  ", mode: nil, hasPhoto: false))
  }

  // MARK: - The model's words made fit for speech

  func testMarkdownAndListMarksAreDroppedFromTheAnswer() {
    let raw = "**Paris** is the capital of France.\n\n- It sits on the `Seine`.\n1. Population: about 2 million."
    XCTAssertEqual(
      OfflineBrain.tidy(raw),
      "Paris is the capital of France. It sits on the Seine. Population: about 2 million.")
  }

  func testALongAnswerIsCutAtASentenceEndPastTheLimit() {
    let sentence = "Here are exactly seven words in it."
    let long = Array(repeating: sentence, count: 20).joined(separator: " ")
    let cut = OfflineBrain.tidy(long)
    let words = cut.split(separator: " ").count
    // Nine sentences of seven words: the first count past 60 that ends a sentence.
    XCTAssertEqual(words, 63)
    XCTAssertTrue(cut.hasSuffix("."))
    // A short answer is left whole.
    XCTAssertEqual(OfflineBrain.tidy("  Two   words.  "), "Two words.")
  }

  // MARK: - Replies

  private struct FakeModel: OnDeviceModel {
    var availability: OnDeviceAvailability = .available
    var result: Result<String, OnDeviceModelError> = .success("")
    func answer(_ question: String, instructions: String) async throws -> String { try result.get() }
  }

  @MainActor
  func testAnAnswerFromTheModelIsSpokenAndMarkedAsFromThisPhone() async {
    let brain = OfflineBrain(model: FakeModel(result: .success("**Four.** Two plus two is four.")))
    let reply = await brain.reply(to: "what's two plus two", id: "t1")
    XCTAssertEqual(reply?.speech, "Four. Two plus two is four.")
    XCTAssertEqual(reply?.display, reply?.speech)
    XCTAssertEqual(reply?.route, OfflineBrain.route)
    XCTAssertEqual(reply?.ok, true)
  }

  /// Apple's guardrails decline benign questions at times; a declined question is handed on to
  /// direct mode or the queue like a failure, so Claude can answer it later.
  @MainActor
  func testNoModelADeclineOrAFailureHandsTheQuestionOn() async {
    for model in [
      FakeModel(availability: .deviceNotEligible, result: .success("never asked")),
      FakeModel(availability: .appleIntelligenceOff, result: .success("never asked")),
      FakeModel(result: .failure(.declined("guardrail"))),
      FakeModel(result: .failure(.failed("rate limited"))),
      FakeModel(result: .success("   ")),
    ] {
      let reply = await OfflineBrain(model: model).reply(to: "what's the time in Tokyo", id: "t3")
      XCTAssertNil(reply, "\(model.availability) \(model.result)")
    }
  }

  func testEveryAvailabilityHasItsOwnWords() {
    let states: [OnDeviceAvailability] = [
      .available, .appleIntelligenceOff, .deviceNotEligible, .modelNotReady, .needsIOS26, .other("x"),
    ]
    XCTAssertEqual(Set(states.map(\.words)).count, states.count)
    XCTAssertTrue(states.allSatisfy { !$0.words.isEmpty })
    XCTAssertTrue(OnDeviceAvailability.available.ready)
    XCTAssertFalse(OnDeviceAvailability.modelNotReady.ready)
    XCTAssertEqual(NoOnDeviceModel().availability, .needsIOS26)
  }
}

// MARK: - The morning brief

final class MorningBriefTests: XCTestCase {
  private let calendar = Calendar(identifier: .gregorian)

  private func at(_ hour: Int, day: Int = 18) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 10))!
  }

  func testTheBriefIsDueOnceADayInTheMorning() {
    let rule = MorningBriefRule()
    XCTAssertTrue(rule.due(now: at(7), lastSaid: nil, calendar: calendar))
    XCTAssertTrue(rule.due(now: at(5), lastSaid: at(9, day: 17), calendar: calendar), "Yesterday's does not count")
    XCTAssertFalse(rule.due(now: at(7), lastSaid: at(6), calendar: calendar), "Already said today")
    XCTAssertFalse(rule.due(now: at(4), lastSaid: nil, calendar: calendar), "Too early")
    XCTAssertFalse(rule.due(now: at(12), lastSaid: nil, calendar: calendar), "Noon is the end")
    XCTAssertFalse(rule.due(now: at(15), lastSaid: nil, calendar: calendar))
    // UI tests run at any hour, but still once a day.
    let anyHour = MorningBriefRule(anyHour: true)
    XCTAssertTrue(anyHour.due(now: at(15), lastSaid: nil, calendar: calendar))
    XCTAssertFalse(anyHour.due(now: at(15), lastSaid: at(14), calendar: calendar))
  }

  private func reply(_ speech: String, lines: [String] = []) -> MorningBriefReply {
    MorningBriefReply(
      speech: speech, cards: [GlanceCard(type: "brief", title: "Morning brief", lines: lines)], card_size: 600)
  }

  @MainActor
  func testTheDayIsMarkedOnlyWhenTheBriefCameBack() async {
    let store = UserDefaults(suiteName: "brief-\(UUID().uuidString)")!
    let brief = MorningBrief(rule: MorningBriefRule(anyHour: true), store: store)
    let now = at(7)
    // The PC's switch is off: nothing said, and asked again next time.
    var got = await brief.deliver(now: now) { throw BackendError.rejected(404, "off") }
    XCTAssertNil(got)
    XCTAssertNil(brief.lastSaid)
    // The PC could not be reached: the same.
    got = await brief.deliver(now: now) { throw BackendError.unreachable("no route") }
    XCTAssertNil(got)
    XCTAssertNil(brief.lastSaid)
    // It came back: said, and the day is marked, so the next don asks nothing.
    var asked = 0
    got = await brief.deliver(now: now) {
      asked += 1
      return self.reply("Good morning. Nothing is due.", lines: ["Nothing is due."])
    }
    XCTAssertEqual(got?.speech, "Good morning. Nothing is due.")
    XCTAssertEqual(brief.lastSaid, now)
    got = await brief.deliver(now: now.addingTimeInterval(3600)) {
      asked += 1
      return self.reply("again")
    }
    XCTAssertNil(got)
    XCTAssertEqual(asked, 1, "Once a day")
  }

  func testTheCardsLinesAreShownAndTheSpeechWhenThereAreNone() {
    XCTAssertEqual(MorningBrief.display(reply("Hello.", lines: ["Today: water the fern.", "Next up: x."])), "Today: water the fern.\nNext up: x.")
    XCTAssertEqual(MorningBrief.display(reply("Good morning. Nothing is due.")), "Good morning. Nothing is due.")
  }

  func testTheMorningBriefSwitchIsSavedWithTheOthers() {
    let store = UserDefaults(suiteName: "brain-\(UUID().uuidString)")!
    var flags = BrainFlags()
    flags.morningBrief = true
    flags.save(to: store)
    XCTAssertEqual(BrainFlags.load(from: store), flags)
    XCTAssertTrue(BrainFlags.load(from: store, launch: "offlineBrain,morningBrief").morningBrief)
    XCTAssertFalse(BrainFlags.load(from: store, launch: "offlineBrain").morningBrief)
  }
}
