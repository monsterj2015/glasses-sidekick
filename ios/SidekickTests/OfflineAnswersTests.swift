import XCTest

@testable import Sidekick

/// The PC can't be reached: which part of the phone answers, and what waits for the PC.
@MainActor
final class OfflineAnswersTests: XCTestCase {
  private var asked: [String] = []

  private func command(_ words: String) -> PendingCommand {
    PendingCommand(id: "c1", transcript: words, time: "2026-12-18T10:00:00", hasImage: false)
  }

  /// Every part answers with its own name, so a test can see which one was used.
  private func answers(
    on: OfflineAnswers.On = .init(phoneCopy: true, offlineBrain: true, directMode: true),
    mode: ((String) -> String?)? = { _ in nil }, copyKnows: Bool = false, brainKnows: Bool = true
  ) -> OfflineAnswers {
    OfflineAnswers(
      on: on, mode: mode,
      live: { [weak self] _, _ in
        self?.asked.append("live")
        return LocalReply(speech: "live", display: "live")
      },
      copy: { [weak self] _ in
        self?.asked.append("copy")
        return copyKnows ? LocalReply(speech: "copy", display: "copy") : nil
      },
      brain: { [weak self] _ in
        self?.asked.append("brain")
        return brainKnows ? LocalReply(speech: "brain", display: "brain") : nil
      },
      direct: { [weak self] _, _ in
        self?.asked.append("direct")
        return LocalReply(speech: "direct", display: "direct")
      })
  }

  func testALiveQuestionIsAnsweredByThePhoneItself() async {
    let reply = await answers().reply(to: command("what's the weather in Boston"), jpeg: nil, problem: nil)
    XCTAssertEqual(reply?.speech, "live")
    XCTAssertEqual(asked, ["live"])
  }

  func testWhenThePCAnsweredWithAnErrorTheWeatherServiceIsNotAsked() async {
    let reply = await answers().reply(
      to: command("what's the weather in Boston"), jpeg: nil, problem: "The PC is over today's limit.")
    XCTAssertEqual(reply?.speech, "The PC is over today's limit.")
    XCTAssertEqual(reply?.ok, false)
    XCTAssertTrue(asked.isEmpty)
  }

  func testThePhoneCopyComesBeforeTheOfflineBrain() async {
    let reply = await answers(copyKnows: true).reply(to: command("where are my keys"), jpeg: nil, problem: nil)
    XCTAssertEqual(reply?.speech, "copy")
    XCTAssertEqual(asked, ["copy"])
  }

  func testAPlainQuestionGoesToTheOfflineBrainThenToDirectMode() async {
    let first = await answers().reply(to: command("how many ounces in a pound"), jpeg: nil, problem: nil)
    XCTAssertEqual(first?.speech, "brain")
    asked = []
    let second = await answers(brainKnows: false).reply(to: command("how many ounces in a pound"), jpeg: nil, problem: nil)
    XCTAssertEqual(second?.speech, "direct")
    XCTAssertEqual(asked, ["copy", "brain", "direct"])
  }

  func testAQuestionWithAPhotoSkipsTheOfflineBrain() async {
    let reply = await answers().reply(to: command("what is this"), jpeg: Data([1]), problem: nil)
    XCTAssertEqual(reply?.speech, "direct")
    XCTAssertEqual(asked, ["copy", "direct"])
  }

  func testACommandThePCMustSaveWaitsInTheQueue() async {
    let rules: (String) -> String? = { $0.contains("receipt") ? "receipt" : nil }
    let reply = await answers(mode: rules).reply(to: command("log this receipt"), jpeg: nil, problem: nil)
    XCTAssertNil(reply)
    XCTAssertEqual(asked, ["copy"], "neither the offline brain nor direct mode is asked")
  }

  func testACommandThatOnlyMentionsTheWeatherIsNotALiveQuestion() async {
    let rules: (String) -> String? = { $0.contains("remind") ? "brain" : nil }
    let reply = await answers(mode: rules).reply(
      to: command("remind me to check the weather tomorrow"), jpeg: nil, problem: nil)
    XCTAssertNil(reply)
    XCTAssertFalse(asked.contains("live"))
  }

  func testWithEverySwitchOffOrNoRulesYetNothingAnswers() async {
    let off = await answers(on: .init()).reply(to: command("how many ounces in a pound"), jpeg: nil, problem: nil)
    XCTAssertNil(off)
    XCTAssertTrue(asked.isEmpty)
    let noRules = await answers(mode: nil).reply(to: command("how many ounces in a pound"), jpeg: nil, problem: nil)
    XCTAssertNil(noRules, "without the PC's rules the phone can't tell a question from a command to save")
    XCTAssertEqual(asked, ["copy"])
  }
}
