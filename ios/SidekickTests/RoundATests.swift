import CoreGraphics
import XCTest

@testable import Sidekick

/// Round A: listening's two-minute text and wake word, the latency split, the signing
/// reminder, the hand skeleton, the glasses check's summary and the Glance deck for a reply.
/// Pure logic; no microphone, camera or model.
final class RoundATests: XCTestCase {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  // MARK: - Listening rules

  func testSaveThatMatchesTheBackendsKeyword() {
    for yes in ["save that", "Sidekick, save that", "keep that", "save what I just said", "  sidekick save that please"] {
      XCTAssertTrue(ListeningRules.isSaveThat(yes), yes)
    }
    for no in ["what did I save", "save the date", "please save that", "savethat"] {
      XCTAssertFalse(ListeningRules.isSaveThat(no), no)
    }
  }

  func testPauseAndResumeAreWholeCommandsOnly() {
    XCTAssertEqual(ListeningRules.pauseCommand("pause"), true)
    XCTAssertEqual(ListeningRules.pauseCommand("Sidekick, pause."), true)
    XCTAssertEqual(ListeningRules.pauseCommand("stop listening"), true)
    XCTAssertEqual(ListeningRules.pauseCommand("resume"), false)
    XCTAssertNil(ListeningRules.pauseCommand("pause the music"))
    XCTAssertNil(ListeningRules.pauseCommand("what's the weather"))
  }

  func testTheWordsBeforeTheLastWakeWordAreKept() {
    XCTAssertEqual(ListeningRules.beforeWake("the budget is fine. Sidekick, save that"), "the budget is fine")
    XCTAssertEqual(ListeningRules.beforeWake("Sidekick save that"), "")
    XCTAssertNil(ListeningRules.beforeWake("no wake word here"))
  }

  func testALineCarriesItsTime() {
    let utc = TimeZone(identifier: "UTC")!
    XCTAssertEqual(ListeningRules.line(t0, "hello", zone: utc), "[08:00:00] hello")
    XCTAssertEqual(ListeningRules.duration(100), "1 min 40 s")
    XCTAssertEqual(ListeningRules.duration(35), "35 s")
  }

  // MARK: - Heard

  func testAWakeWordCommandIsFoundAndItsWordsAreNotSaved() {
    var heard = Heard()
    heard.take("we should book the venue by Friday", start: 0, end: 3, final: true, at: t0)
    heard.take("Sidekick what time is it", start: 4, end: 6, final: true, at: t0.addingTimeInterval(4))
    XCTAssertEqual(heard.command(open: false)?.lowercased(), "what time is it")
    heard.consume(openedAt: nil)
    XCTAssertNil(heard.command(open: false), "a used command does not trigger again")
    let saved = heard.text(now: t0.addingTimeInterval(10), zone: TimeZone(identifier: "UTC")!)
    XCTAssertEqual(saved, "[08:00:00] we should book the venue by Friday")
  }

  /// Dec 19 phone test: a second "save that" a minute later re-sent a promise already saved.
  func testASecondSaveSendsOnlyWhatWasHeardSinceTheFirst() {
    let utc = TimeZone(identifier: "UTC")!
    var heard = Heard()
    XCTAssertFalse(heard.nothingNewSinceSave(now: t0), "nothing saved yet")
    heard.take("I'll send Priya the lab report by Thursday", start: 0, end: 3, final: true, at: t0)
    XCTAssertEqual(heard.text(now: t0 + 5, zone: utc), "[08:00:00] I'll send Priya the lab report by Thursday")
    heard.markSaved(upTo: heard.latest)
    XCTAssertEqual(heard.text(now: t0 + 60, zone: utc), "", "already saved")
    XCTAssertTrue(heard.nothingNewSinceSave(now: t0 + 60))
    heard.take("and the slides on Monday", start: 61, end: 63, final: true, at: t0 + 61)
    XCTAssertFalse(heard.nothingNewSinceSave(now: t0 + 65))
    XCTAssertEqual(heard.text(now: t0 + 65, zone: utc), "[08:01:01] and the slides on Monday")
    // Two minutes on, nothing is held at all: that is "nothing heard", not "nothing new".
    XCTAssertFalse(heard.nothingNewSinceSave(now: t0 + 400))
    // An older mark never moves the line back.
    heard.markSaved(upTo: 63)
    heard.markSaved(upTo: 1)
    XCTAssertEqual(heard.savedUpTo, 63)
  }

  /// A save the PC never got marks nothing: "say save that again once your PC is back" still
  /// has the words (the reviewer's catch: marking at send time lost them).
  @MainActor
  func testASaveThePCDidNotGetLeavesTheWordsForTheNextSave() {
    let listener = Listener()
    listener.inject("I'll send Priya the lab report by Thursday")
    let first = listener.saveText()
    XCTAssertNotNil(first.text)
    XCTAssertEqual(first.words, 8)
    SaveThat.finished(first, state: .failed, listener: listener)
    SaveThat.finished(first, state: .queued, listener: listener)
    XCTAssertEqual(listener.saveText().text, first.text, "not saved: the same words go again")
    XCTAssertNil(SaveThat.nothingNewReply("Sidekick, save that", listener: listener))
    SaveThat.finished(first, state: .done, listener: listener)
    XCTAssertNil(listener.saveText().text)
    XCTAssertEqual(SaveThat.nothingNewReply("Sidekick, save that", listener: listener)?.speech, SaveThat.nothingNew)
    XCTAssertNil(SaveThat.nothingNewReply("what time is it", listener: listener))
    XCTAssertNil(SaveThat.take("what time is it", listener: listener))
  }

  func testAGuessIsReplacedByTheFinalText() {
    var heard = Heard()
    heard.take("lunch is at", start: 0, end: 1, final: false, at: t0)
    heard.take("lunch is at noon", start: 0, end: 1.5, final: true, at: t0)
    XCTAssertEqual(heard.current, "lunch is at noon")
    XCTAssertEqual(heard.words(now: t0), 4)
  }

  func testTextOlderThanTwoMinutesIsDropped() {
    var heard = Heard()
    heard.take("old words", start: 0, end: 1, final: true, at: t0)
    heard.take("new words", start: 130, end: 131, final: true, at: t0.addingTimeInterval(130))
    XCTAssertEqual(heard.kept(now: t0.addingTimeInterval(130)).map(\.text), ["new words"])
    XCTAssertEqual(heard.seconds(now: t0.addingTimeInterval(140)), 10)
  }

  func testArmedListeningTakesTheNextWordsWithoutTheWakeWord() {
    var heard = Heard()
    heard.take("earlier chatter", start: 0, end: 2, final: true, at: t0)
    heard.skipToNow()
    XCTAssertEqual(heard.command(open: true), "")
    heard.take("what is this plant", start: 3, end: 5, final: true, at: t0.addingTimeInterval(3))
    XCTAssertEqual(heard.command(open: true), "what is this plant")
    heard.consume(openedAt: 2)
    // The command is not part of what is saved; the chatter before it is.
    XCTAssertEqual(heard.kept(now: t0.addingTimeInterval(6)).map(\.text), ["earlier chatter"])
  }

  func testAPressInTheMiddleOfSpeechKeepsOnlyTheNewWords() {
    // SpeechAnalyzer keeps growing one piece while someone talks without a pause.
    var heard = Heard()
    heard.take("talking about lunch", start: 0, end: 3, final: false, at: t0)
    heard.skipToNow()
    heard.take("talking about lunch what is this", start: 0, end: 5, final: false, at: t0.addingTimeInterval(5))
    XCTAssertEqual(heard.command(open: true), "what is this")
    heard.take("talking about lunch what is this", start: 0, end: 5, final: true, at: t0.addingTimeInterval(5))
    XCTAssertEqual(heard.current, "what is this", "the final text replaces the guess without repeating it")
  }

  func testClearingDropsEverything() {
    var heard = Heard()
    heard.take("something private", start: 0, end: 1, final: true, at: t0)
    heard.clear()
    XCTAssertEqual(heard.text(now: t0), "")
  }

  // MARK: - Latency

  func testTheLatencySplitTakesTheServersShareOutOfTheUpload() {
    let marks = ["press": 0, "release": 1000, "photo": 1600, "upload": 1700, "first_byte": 3200, "first_audio": 3300]
    let record = LatencyRecord.make(id: "a", at: t0, kind: "hold", marks: marks, serverMs: 1100)
    XCTAssertEqual(record?.capture, 700)
    XCTAssertEqual(record?.upload, 400)
    XCTAssertEqual(record?.server, 1100)
    XCTAssertEqual(record?.firstAudio, 100)
    XCTAssertEqual(record?.total, 2300)
  }

  func testAWakeWordAnswerCountsFromTheLastWordHeard() {
    let marks = ["press": 0, "release": 0, "upload": 10, "first_byte": 900, "first_audio": 950]
    let record = LatencyRecord.make(id: "w", at: t0, kind: "wake word", marks: marks, serverMs: 700, leadMs: 1250)
    XCTAssertEqual(record?.total, 2200)
  }

  func testACommandThatNeverReachedThePCHasNoRecord() {
    XCTAssertNil(LatencyRecord.make(id: "x", at: t0, kind: "hold", marks: ["press": 0, "release": 5], serverMs: nil))
  }

  func testTheLogKeepsTheNewestTen() {
    var list: [LatencyRecord] = []
    for index in 0..<12 {
      list = LatencyLog.adding(LatencyRecord(id: "\(index)", at: t0, kind: "wake word", total: index * 100), to: list)
    }
    XCTAssertEqual(list.count, 10)
    XCTAssertEqual(list.first?.id, "11")
    XCTAssertEqual(LatencyLog.wakeMedian(list), 700)
    XCTAssertEqual(LatencyRecord.seconds(1460), "1.5 s")
    XCTAssertEqual(LatencyRecord.seconds(nil), "\u{2014}")
  }

  // MARK: - Signing reminder

  func testTheReminderIsAtNineTheDayBefore() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let expiry = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 15))!
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!
    let fire = SigningReminder.when(expiry: expiry, now: now, calendar: calendar)
    XCTAssertEqual(fire, calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9)))
  }

  func testALateReminderComesAtOnceAndNoneAfterExpiry() {
    let expiry = t0.addingTimeInterval(5 * 3600)
    XCTAssertEqual(SigningReminder.when(expiry: expiry, now: t0), t0.addingTimeInterval(60))
    XCTAssertNil(SigningReminder.when(expiry: t0, now: t0.addingTimeInterval(1)))
  }

  // MARK: - Hand skeleton

  func testTheSkeletonHasTwentyOneJointsAndTheirBones() {
    XCTAssertEqual(HandSkeleton.joints.count, 21)
    XCTAssertEqual(HandSkeleton.bones.count, 23)
    XCTAssertTrue(HandSkeleton.bones.allSatisfy { $0.0 < 21 && $0.1 < 21 })
  }

  func testAPointIsPlacedWithYFlippedAndMirroredForTheFrontCamera() {
    let size = CGSize(width: 300, height: 400)
    let middle = HandSkeleton.place(CGPoint(x: 0.5, y: 0.5), in: size, aspect: 0.75, mirrored: false)
    XCTAssertEqual(middle.x, 150, accuracy: 0.01)
    XCTAssertEqual(middle.y, 200, accuracy: 0.01)
    let top = HandSkeleton.place(CGPoint(x: 0.25, y: 1), in: size, aspect: 0.75, mirrored: false)
    XCTAssertEqual(top.y, 0, accuracy: 0.01)
    XCTAssertEqual(top.x, 75, accuracy: 0.01)
    let mirrored = HandSkeleton.place(CGPoint(x: 0.25, y: 1), in: size, aspect: 0.75, mirrored: true)
    XCTAssertEqual(mirrored.x, 225, accuracy: 0.01)
  }

  // MARK: - Glasses check

  func testTheCheckSummaryCountsEachResult() {
    var steps = CheckStep.all
    XCTAssertEqual(steps.count, 10)
    for index in steps.indices { steps[index].result = index < 4 ? .pass : .skipped }
    steps[2].result = .fail
    steps[2].detail = "No photo in 20 s"
    XCTAssertEqual(CheckSummary.line(steps), "3 passed, 1 failed, 6 skipped")
    XCTAssertTrue(CheckSummary.spoken(steps).hasSuffix("Photo failed: No photo in 20 s"))
    XCTAssertEqual(CheckSummary.fps(frames: 240, seconds: 10), "24.0")
  }

  // MARK: - Glance deck for a reply

  func testAKeysReplyBecomesAPhotoCard() {
    var item = HistoryItem(id: "1", transcript: "where are my keys", state: .done)
    XCTAssertNil(item.glanceDeck)
    item.speech = "On the hall table."
    item.photoID = "cap-9"
    let deck = item.glanceDeck
    XCTAssertEqual(deck?.cards.first?.type, "image")
    XCTAssertEqual(deck?.cards.first?.capture_id, "cap-9")
  }
}
