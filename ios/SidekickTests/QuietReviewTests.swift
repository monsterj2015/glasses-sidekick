import AVFoundation
import XCTest

@testable import Sidekick

/// Brain 2.0 on the phone: quiet-moment delivery and spaced review.
@MainActor
final class QuietReviewTests: XCTestCase {
  private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

  private func now(_ after: TimeInterval, heard: TimeInterval?, busy: Bool = false, motion: QuietMoment.Motion = .unknown)
    -> QuietMoment.Now
  {
    QuietMoment.Now(date: t0 + after, lastHeard: heard.map { t0 + $0 }, busy: busy, motion: motion)
  }

  // MARK: - Quiet moments

  func testAQuietMomentIsNoSpeechForAWhileAndNothingGoingOn() {
    let rule = QuietMoment.Rule()
    XCTAssertFalse(QuietMoment.quiet(now(10, heard: 0), rule: rule), "someone spoke ten seconds ago")
    XCTAssertTrue(QuietMoment.quiet(now(20, heard: 0), rule: rule))
    XCTAssertTrue(QuietMoment.quiet(now(0, heard: nil), rule: rule), "microphone off: nothing is known, so nothing is held")
    XCTAssertFalse(QuietMoment.quiet(now(60, heard: 0, busy: true), rule: rule), "Sidekick is speaking or working")
    XCTAssertFalse(QuietMoment.quiet(now(60, heard: 0, motion: .busy), rule: rule))
    XCTAssertTrue(QuietMoment.quiet(now(60, heard: 0, motion: .walking), rule: rule))
    XCTAssertTrue(QuietMoment.quiet(now(60, heard: 0, motion: .idle), rule: rule))
  }

  func testANudgeWaitsForTheConversationToEnd() {
    let quiet = QuietMoment()
    var said: [String] = []
    quiet.offer("brief", on: true, now: now(0, heard: -2)) { said.append("brief") }
    XCTAssertTrue(said.isEmpty, "mid-conversation")
    quiet.tick(now(10, heard: 8))
    XCTAssertTrue(said.isEmpty, "still talking")
    quiet.tick(now(30, heard: 8))
    XCTAssertEqual(said, ["brief"], "twenty seconds of quiet")
    XCTAssertEqual(quiet.count, 0)
    quiet.tick(now(60, heard: 8))
    XCTAssertEqual(said.count, 1, "said once")
  }

  func testUrgentOnesAndASwitchedOffFeatureGoNow() {
    let quiet = QuietMoment()
    var said: [String] = []
    quiet.offer("trigger", urgent: true, on: true, now: now(0, heard: 0)) { said.append("trigger") }
    quiet.offer("brief", on: false, now: now(0, heard: 0)) { said.append("brief") }
    quiet.offer("quiz", on: true, now: now(30, heard: 0)) { said.append("quiz") }
    XCTAssertEqual(said, ["trigger", "brief", "quiz"], "urgent; switched off; already quiet")
  }

  func testOneAtATimeInTheOrderTheyCame() {
    let quiet = QuietMoment()
    var said: [String] = []
    quiet.offer("brief", on: true, now: now(0, heard: 0)) { said.append("brief") }
    // Quiet by now, but one is already waiting: this one queues behind it.
    quiet.offer("quiz", on: true, now: now(25, heard: 0)) { said.append("quiz") }
    XCTAssertTrue(said.isEmpty)
    quiet.tick(now(26, heard: 0))
    XCTAssertEqual(said, ["brief"])
    quiet.tick(now(28, heard: 0, busy: true))
    XCTAssertEqual(said, ["brief"], "the brief is being said")
    quiet.tick(now(50, heard: 0))
    XCTAssertEqual(said, ["brief", "quiz"])
  }

  func testAfterTheTimeLimitItIsSaidAnywayButNeverOverSidekickItself() {
    let quiet = QuietMoment()
    quiet.rule.maxHold = 600
    var said = 0
    quiet.offer("brief", on: true, now: now(0, heard: 0)) { said += 1 }
    quiet.tick(now(599, heard: 595))
    XCTAssertEqual(said, 0, "a long conversation")
    quiet.tick(now(600, heard: 598, busy: true))
    XCTAssertEqual(said, 0, "not over a command")
    quiet.tick(now(602, heard: 600))
    XCTAssertEqual(said, 1, "held ten minutes: said even though people are still talking")
  }

  func testTurningTheFeatureOffSaysTheFirstAndGivesUpTheRest() {
    let quiet = QuietMoment()
    var said: [String] = []
    var dropped: [String] = []
    quiet.offer("brief", on: true, now: now(0, heard: 0)) { said.append("brief") }
    quiet.offer("quiz", on: true, now: now(1, heard: 0), drop: { dropped.append("quiz") }) { said.append("quiz") }
    quiet.flush(now: t0 + 2)
    XCTAssertEqual(said, ["brief"], "two at once would cut each other off")
    XCTAssertEqual(dropped, ["quiz"], "the quiz is told, so it comes round again")
    XCTAssertEqual(quiet.count, 0)
  }

  func testNothingElseIsSaidWhileTheLastOnesClipIsStillOnItsWay() {
    let quiet = QuietMoment()
    var said: [String] = []
    // Both arrive in the same quiet moment; the first one's clip has not started, so
    // nothing looks busy yet.
    quiet.offer("brief", on: true, now: now(30, heard: 0)) { said.append("brief") }
    quiet.offer("quiz", on: true, now: now(31, heard: 0)) { said.append("quiz") }
    XCTAssertEqual(said, ["brief"])
    quiet.tick(now(32, heard: 0))
    XCTAssertEqual(said, ["brief"], "still inside the five seconds")
    quiet.tick(now(36, heard: 0, busy: true))
    XCTAssertEqual(said, ["brief"], "the brief is playing by now")
    quiet.tick(now(90, heard: 0))
    XCTAssertEqual(said, ["brief", "quiz"])
  }

  func testAStaleNudgeIsDroppedNotSaid() {
    let quiet = QuietMoment()
    var said = 0
    var dropped = 0
    quiet.offer("brief", on: true, now: now(0, heard: 0), drop: { dropped += 1 }) { said += 1 }
    // The app slept through the morning.
    quiet.tick(now(3 * 60 * 60, heard: 0))
    XCTAssertEqual(said, 0)
    XCTAssertEqual(dropped, 1)
    XCTAssertEqual(quiet.count, 0)
  }

  // MARK: - Spaced review

  private let quiz = ReviewDue.Quiz(id: 3, question: "What's the wifi password at the cabin?", answer: "trout42", saved: "on Tuesday")

  func testAQuizIsFetchedOnceAndNotAgainWhileItIsInHand() async {
    let review = SpacedReview()
    var fetches = 0
    let fetch: () async throws -> ReviewDue = {
      fetches += 1
      return ReviewDue(quiz: self.quiz, waiting: 2)
    }
    let first = await review.due(now: t0, fetch: fetch)
    XCTAssertEqual(first, quiz)
    XCTAssertEqual(review.inHand, 3)
    let again = await review.due(now: t0 + 3_600, fetch: fetch)
    XCTAssertNil(again, "one at a time")
    XCTAssertEqual(fetches, 1)

    var told: [Int] = []
    await review.said(3) { id in
      told.append(id)
      return ReviewAsked(ok: true, next: "in 3 days")
    }
    XCTAssertEqual(told, [3])
    XCTAssertNil(review.inHand)
    let soon = await review.due(now: t0 + 3_700, fetch: fetch)
    XCTAssertEqual(soon, quiz, "ten minutes after the last ask the PC is asked again")
    XCTAssertEqual(fetches, 2)
  }

  func testThePCIsNotAskedMoreOftenThanEveryTenMinutes() async {
    let review = SpacedReview()
    var fetches = 0
    let fetch: () async throws -> ReviewDue = {
      fetches += 1
      return ReviewDue(quiz: nil, waiting: 0)
    }
    for seconds in stride(from: 0.0, to: 600.0, by: 30.0) {
      let quiz = await review.due(now: t0 + seconds, fetch: fetch)
      XCTAssertNil(quiz)
    }
    XCTAssertEqual(fetches, 1, "the app refreshes every 30 seconds")
    _ = await review.due(now: t0 + 600, fetch: fetch)
    XCTAssertEqual(fetches, 2)
  }

  func testASwitchedOffOrUnreachablePCGivesNoQuizAndAQuizThatCannotBeToldIsLetGo() async {
    let review = SpacedReview()
    let off = await review.due(now: t0) { throw BackendError.rejected(404, "off") }
    XCTAssertNil(off)
    let away = await review.due(now: t0 + 700) { throw BackendError.unreachable("off") }
    XCTAssertNil(away)
    XCTAssertNil(review.inHand)

    _ = await review.due(now: t0 + 1_400) { ReviewDue(quiz: self.quiz, waiting: 1) }
    await review.said(3) { _ in throw BackendError.unreachable("off") }
    XCTAssertNil(review.inHand, "it stays due on the PC and comes round again")

    _ = await review.due(now: t0 + 2_100) { ReviewDue(quiz: self.quiz, waiting: 1) }
    review.letGo()
    XCTAssertNil(review.inHand, "given up unsaid: the PC is not told, so it is still due")
  }

  func testWhatAQuizSaysAndShows() {
    let lines = SpacedReview.lines(quiz)
    XCTAssertEqual(lines.question, "Quick review. What's the wifi password at the cabin?")
    XCTAssertEqual(lines.answer, "The answer: trout42")
    XCTAssertEqual(SpacedReview.display(quiz), "What's the wifi password at the cabin?\ntrout42\nSaved on Tuesday.")
    var bare = quiz
    bare.saved = nil
    XCTAssertEqual(SpacedReview.display(bare), "What's the wifi password at the cabin?\ntrout42")
  }

  func testThePauseIsARealClipOfSilence() throws {
    let wav = SilentClip.wav(seconds: 6)
    XCTAssertEqual(wav.count, 44 + 6 * 8_000 * 2)
    XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
    XCTAssertTrue(wav.dropFirst(44).allSatisfy { $0 == 0 })
    let player = try AVAudioPlayer(data: wav)
    XCTAssertEqual(player.duration, 6, accuracy: 0.05)
    XCTAssertEqual(SilentClip.wav(seconds: 0).count, 44)
  }

  func testTheNewSwitchesAreOffAndSaved() {
    let store = UserDefaults(suiteName: "brain-\(UUID().uuidString)")!
    XCTAssertFalse(BrainFlags.load(from: store).quietMoments)
    XCTAssertFalse(BrainFlags.load(from: store).review)
    var flags = BrainFlags()
    flags.quietMoments = true
    flags.review = true
    flags.save(to: store)
    XCTAssertEqual(BrainFlags.load(from: store), flags)
    XCTAssertTrue(BrainFlags.load(from: store, launch: "review").review)
    XCTAssertFalse(BrainFlags.load(from: store, launch: "review").quietMoments)
  }
}
