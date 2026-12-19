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

  /// The phone test of Dec 18: "what's the capital of Australia" got "that will have to wait
  /// until the computer is back", logged as an answer. A deferral is now told apart from an
  /// answer and handed on, and the instructions make general knowledge the model's own job.
  func testTheInstructionsMakeGeneralKnowledgeTheModelsOwnJob() {
    let words = OfflineBrain.instructions
    XCTAssertTrue(words.contains("Answer general-knowledge questions yourself"))
    XCTAssertTrue(words.contains("facts, places, history"))
    XCTAssertFalse(words.contains("cannot save, remind, search or look anything up"), "the old blanket ban")
    XCTAssertTrue(words.contains("only for those say it will have to wait"))
    XCTAssertTrue(OfflineBrain.isDeferral("That will have to wait until the computer is back."))
    XCTAssertTrue(OfflineBrain.isDeferral("I can't answer that right now; it needs the computer."))
    XCTAssertTrue(OfflineBrain.isDeferral("I have no access to your notes."))
    XCTAssertFalse(OfflineBrain.isDeferral("Canberra is the capital of Australia."))
    XCTAssertFalse(OfflineBrain.isDeferral("The computer is a machine that follows instructions."))
    // Only the model speaking of itself counts: these are answers.
    XCTAssertFalse(OfflineBrain.isDeferral("Scientists cannot answer that yet."))
    XCTAssertFalse(OfflineBrain.isDeferral("Prisoners had no access to books."))
  }

  @MainActor
  func testADeferralIsHandedOnNotSpokenAsAnAnswer() async {
    let brain = OfflineBrain(model: FakeModel(result: .success("That will have to wait until the computer is back.")))
    let deferred = await brain.ask("what's the capital of Australia", id: "t4")
    XCTAssertEqual(deferred, .deferred)
    let reply = await brain.reply(to: "what's the capital of Australia", id: "t4")
    XCTAssertNil(reply)
    let answered = await OfflineBrain(model: FakeModel(result: .success("Canberra."))).ask("the capital of Australia", id: "t5")
    XCTAssertEqual(answered, .answered("Canberra."))
  }

  /// Answers by question, so the check can be tried without Apple's model.
  private struct ScriptedModel: OnDeviceModel {
    var availability: OnDeviceAvailability = .available
    var answers: [String: String]
    func answer(_ question: String, instructions: String) async throws -> String {
      guard let said = answers[question] else { throw OnDeviceModelError.failed("no script") }
      return said
    }
  }

  @MainActor
  func testTheCheckCountsAnswersDeferralsAndFailures() async {
    XCTAssertEqual(OfflineBrainCheck.questions.count, 12)
    XCTAssertEqual(Set(OfflineBrainCheck.questions).count, 12)
    XCTAssertTrue(OfflineBrainCheck.questions.contains("what is the capital of Australia"), "the Dec 19 wording")
    XCTAssertFalse(OfflineBrainCheck.questions.contains(where: OfflineBrain.needsPC), "every one is the model's to answer")
    var answers = Dictionary(uniqueKeysWithValues: OfflineBrainCheck.questions.map { ($0, "An answer.") })
    answers["what's the capital of Australia"] = "That will have to wait until the computer is back."
    answers["who wrote Pride and Prejudice"] = "I can't answer that one here."
    answers["what's 15 percent of 80"] = nil
    let outcome = await OfflineBrainCheck.outcome(of: OfflineBrain(model: ScriptedModel(answers: answers)))
    XCTAssertEqual(outcome.answered.count, 9)
    XCTAssertEqual(outcome.deferred, ["what's the capital of Australia", "who wrote Pride and Prejudice"])
    XCTAssertEqual(outcome.failed, ["what's 15 percent of 80"])
    XCTAssertEqual(outcome.changed, [], "a scripted model says the same every time")
    XCTAssertEqual(
      outcome.summary,
      "9 of 12 answered. Put off: what's the capital of Australia; who wrote Pride and Prejudice. No answer: what's 15 percent of 80.")
    let all = await OfflineBrainCheck.outcome(of: OfflineBrain(model: FakeModel(result: .success("Yes."))))
    XCTAssertEqual(all.summary, "12 of 12 answered.")
  }

  /// A model that answers on odd calls and puts off on even ones, like the phone on Dec 19.
  private final class Flaky: OnDeviceModel, @unchecked Sendable {
    var availability: OnDeviceAvailability { .available }
    var calls = 0
    var instructionsSeen: [String] = []
    func answer(_ question: String, instructions: String) async throws -> String {
      calls += 1
      instructionsSeen.append(instructions)
      return calls % 2 == 1 ? "Canberra." : "That will have to wait until the computer is back."
    }
  }

  /// A model whose answer changes from one try to the next is named by the check.
  private final class Changing: OnDeviceModel, @unchecked Sendable {
    var availability: OnDeviceAvailability { .available }
    var calls = 0
    func answer(_ question: String, instructions: String) async throws -> String {
      calls += 1
      // First try: an answer. Second try and its firmer retry: put off.
      return calls == 1 ? "Canberra." : "I have no access to that."
    }
  }

  @MainActor
  func testTheCheckShowsAQuestionThatCameOutDifferentlyTheSecondTime() async {
    let outcome = await OfflineBrainCheck.outcome(
      of: OfflineBrain(model: Changing()), questions: ["what's the capital of Australia"], tries: 2)
    XCTAssertEqual(outcome.answered, ["what's the capital of Australia"])
    XCTAssertEqual(outcome.changed, ["what's the capital of Australia"])
    XCTAssertEqual(
      outcome.summary, "1 of 1 answered. Different the second time: what's the capital of Australia.")
  }

  /// Dec 19: a plain fact answered once and put off the next time. A deferral of a question the
  /// rules give the model gets one firmer try before it is handed on.
  @MainActor
  func testAPlainFactPutOffOnceIsAskedOnceMoreFirmly() async {
    let model = Flaky()
    model.calls = 1  // the next call puts it off
    let result = await OfflineBrain(model: model).ask("what's the capital of Australia", id: "t6")
    XCTAssertEqual(result, .answered("Canberra."))
    XCTAssertEqual(model.instructionsSeen, [OfflineBrain.instructions, OfflineBrain.retryInstructions])
  }

  /// Questions only the PC can answer are put off by rule, without asking the model, every time.
  @MainActor
  func testQuestionsOnlyThePCCanAnswerArePutOffByRule() async {
    let model = Flaky()
    let brain = OfflineBrain(model: model)
    for question in [
      "where are my keys", "what's the weather tomorrow", "what's the latest news", "what is this",
      "what did I say about the venue", "what's the stock price of Apple",
    ] {
      let result = await brain.ask(question, id: "t7")
      XCTAssertEqual(result, .deferred, question)
    }
    XCTAssertEqual(model.calls, 0, "the model was never asked")
    // General knowledge, even with "my", "note" or "weather" in it (the reviewer's 36 questions).
    for question in [
      "what do you call a baby kangaroo", "what's the difference between a stock and a bond",
      "how many sides does a hexagon have", "how do I unclog my drain", "how do I get a stain out of my shirt",
      "how long should I rest my steak", "how do I calculate my BMI", "how do I tie my tie",
      "what's the deepest mine in the world", "what's a whole note in music", "what note is middle C",
      "how is a tennis score counted", "who sang Yesterday", "remind me what the capital of Peru is",
      "what's the latest time I can plant tulips", "what's the weather like in Sydney in July",
      "how long do I boil an egg",
    ] {
      XCTAssertFalse(OfflineBrain.needsPC(question), question)
    }
    for question in ["what's my blood type", "what's the price of a stamp", "is this mushroom safe"] {
      XCTAssertTrue(OfflineBrain.needsPC(question), question)
    }
  }

  /// Dec 19: the capital of Australia was put off on the firm second try too, in the
  /// instructions' own words. The second try's instructions hold no deferral wording to copy.
  func testTheFirmSecondTryHoldsNoWordsToPutAQuestionOffWith() {
    XCTAssertNil(OfflineBrain.deferralReason(OfflineBrain.retryInstructions))
    XCTAssertFalse(OfflineBrain.retryInstructions.localizedCaseInsensitiveContains("computer"))
    XCTAssertTrue(OfflineBrain.retryInstructions.contains("Never say or guess who a person is."))
  }

  /// The check's log line is its whole summary, so the PC names the questions put off.
  func testTheCheckSummaryNamesEachQuestionPutOff() {
    var outcome = OfflineBrainCheck.Outcome()
    outcome.answered = ["how many ounces are in a pound"]
    outcome.deferred = ["what's the capital of Australia", "what is the capital of Australia"]
    XCTAssertEqual(
      outcome.summary,
      "1 of 3 answered. Put off: what's the capital of Australia; what is the capital of Australia.")
  }

  func testEveryDeferralWordingHasItsOwnReason() {
    XCTAssertEqual(OfflineBrain.deferralReason("That will have to wait until the computer is back."), "wait_for_computer")
    XCTAssertEqual(OfflineBrain.deferralReason("I'm unable to provide that without the computer."), "unable")
    XCTAssertEqual(OfflineBrain.deferralReason("Sorry, I don't have real-time information here."), "no_live_data")
    XCTAssertEqual(OfflineBrain.deferralReason("I cannot provide that right now."), "cant_answer")
    XCTAssertNil(OfflineBrain.deferralReason("Canberra is the capital of Australia."))
    XCTAssertEqual(Set(OfflineBrain.deferrals.map { $0.code }).count, OfflineBrain.deferrals.count)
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
    // It came back. Until it is said the day is not marked, and no second one is fetched.
    var asked = 0
    got = await brief.deliver(now: now) {
      asked += 1
      return self.reply("Good morning. Nothing is due.", lines: ["Nothing is due."])
    }
    XCTAssertEqual(got?.speech, "Good morning. Nothing is due.")
    XCTAssertNil(brief.lastSaid, "It may be waiting for a quiet moment: not said yet")
    got = await brief.deliver(now: now.addingTimeInterval(60)) {
      asked += 1
      return self.reply("a second one")
    }
    XCTAssertNil(got)
    XCTAssertEqual(asked, 1, "One is already waiting to be said")
    // Dropped unsaid: it is fetched again.
    brief.letGo()
    got = await brief.deliver(now: now) {
      asked += 1
      return self.reply("Good morning. Nothing is due.", lines: ["Nothing is due."])
    }
    XCTAssertNotNil(got)
    XCTAssertEqual(asked, 2)
    // Said: the day is marked, so the next don asks nothing.
    brief.said(now: now)
    XCTAssertEqual(brief.lastSaid, now)
    got = await brief.deliver(now: now.addingTimeInterval(3600)) {
      asked += 1
      return self.reply("again")
    }
    XCTAssertNil(got)
    XCTAssertEqual(asked, 2, "Once a day")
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
