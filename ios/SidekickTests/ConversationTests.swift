import XCTest

@testable import Sidekick

/// Conversation mode (Round C fixes, item 5): follow-ups without the wake word, ended by
/// "thanks" or silence, and speech too quiet to be the wearer's dropped.
@MainActor
final class ConversationTests: XCTestCase {
  func testEndingsAreWholePhrasesOnly() {
    for said in ["Thanks", "thank you!", "That's all.", "that’s all", "stop", "Never mind", "we're done"] {
      XCTAssertTrue(ConversationRules.isEnding(said), said)
    }
    for said in ["stop the timer", "thanks for the recipe, now scale it", "what's all this", "tell me more"] {
      XCTAssertFalse(ConversationRules.isEnding(said), said)
    }
  }

  func testAQuieterVoiceIsSomeoneElse() {
    XCTAssertTrue(ConversationRules.sameSpeaker(started: -20, followUp: -24))
    XCTAssertTrue(ConversationRules.sameSpeaker(started: -20, followUp: -10), "louder is fine")
    XCTAssertFalse(ConversationRules.sameSpeaker(started: -20, followUp: -35), "the TV across the room")
    XCTAssertTrue(ConversationRules.sameSpeaker(started: nil, followUp: -40), "no level: no test")
  }

  func testAConversationRunsUntilThanks() {
    let talk = Conversation()
    XCTAssertEqual(talk.followUp("what about tomorrow", level: -20), .ignore, "no conversation yet")
    talk.start(level: -18)
    XCTAssertTrue(talk.active)
    XCTAssertEqual(talk.followUp("what about tomorrow", level: -22), .command)
    XCTAssertEqual(talk.turns, 2)
    XCTAssertEqual(talk.followUp("thanks", level: -50), .end, "an ending counts however quiet")
    XCTAssertFalse(talk.active)
  }

  func testAnotherVoiceEndsTheConversationWithoutAReply() {
    let talk = Conversation()
    talk.start(level: -18)
    XCTAssertEqual(talk.followUp("and the day after", level: -45), .ignore, "too quiet: the TV")
    XCTAssertFalse(talk.active, "a TV talking on can't hold it open")
  }

  func testSilenceOrANewWakeWord() {
    let talk = Conversation()
    talk.start(level: -18)
    talk.end("silence")
    XCTAssertFalse(talk.active)
    talk.start(level: -30)
    talk.start(level: -12)
    XCTAssertEqual(talk.startLevel, -12, "a wake word starts afresh with its own level")
    XCTAssertEqual(talk.turns, 1)
  }

  func testAWindowOpensOnlyForTheWearersReplyOnce() {
    let talk = Conversation()
    XCTAssertFalse(talk.takeWindow(), "no conversation")
    talk.start(level: -18)
    XCTAssertTrue(talk.takeWindow(), "the reply to the command")
    XCTAssertTrue(talk.isFollowUp(woken: false))
    XCTAssertFalse(talk.windowOpen, "one utterance per window")
    XCTAssertFalse(talk.takeWindow(), "the phone's own line (\"I'm listening again.\") opens nothing")
    XCTAssertEqual(talk.followUp("and tomorrow", level: -20), .command)
    XCTAssertTrue(talk.takeWindow(), "the follow-up's reply gets its own window")
  }

  func testAStaleWindowCantSwallowTheNextCommand() {
    let talk = Conversation()
    talk.start(level: -18)
    XCTAssertTrue(talk.takeWindow())
    talk.end("listener_stopped")  // "pause", a call, the background
    XCTAssertFalse(talk.windowOpen)
    XCTAssertFalse(talk.isFollowUp(woken: false), "after resume, a button press is a fresh start")
    talk.start(level: -18)
    XCTAssertTrue(talk.takeWindow())
    talk.closeWindow()  // the glasses' button
    XCTAssertFalse(talk.isFollowUp(woken: false))
  }

  func testSilenceInTheWindowEndsIt() {
    let talk = Conversation()
    talk.start(level: -18)
    XCTAssertTrue(talk.takeWindow())
    talk.windowExpired()
    XCTAssertFalse(talk.active)
  }

  func testTheWindowLengthComesFromTuning() {
    XCTAssertEqual(Tuning().followup_s, 8)
    XCTAssertEqual(Tuning().spoken_words, 25)
  }

  func testTheFollowUpEarconIsSoftAndShort() {
    let notes = EarconSynth.notes(for: "followup")
    XCTAssertEqual(notes.count, 1)
    XCTAssertLessThan(notes[0].level, 0.6)
  }
}
