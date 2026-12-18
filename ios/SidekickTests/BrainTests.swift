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
