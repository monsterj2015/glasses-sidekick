import UIKit
import XCTest

@testable import Sidekick

/// Round B, part 1: the fixes from the phone test of Dec 18 on build 50339336003.
final class RoundBTests: XCTestCase {
  private let start = ISO8601DateFormatter().date(from: "2026-12-18T19:00:00Z")!

  private final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
  }

  private func outbox(_ clock: Clock) -> Outbox {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
    return Outbox(queue: OfflineQueue(folder: folder), now: { clock.now })
  }

  private func command(_ id: String, _ said: String, _ kind: OfflineKind?) -> PendingCommand {
    var command = PendingCommand(id: id, transcript: said, time: "2026-12-18T19:00:00Z", hasImage: false)
    command.offline = kind
    return command
  }

  // MARK: - 1. PC off is a calm state with one card

  /// The phone test: the lens went red with "Something went wrong" and three cards said the
  /// same thing. A PC that can't be reached is not an error of the app.
  func testAnUnreachablePCIsOfflineNotAnError() {
    let off = Outbox.outcome(why: "PC not reachable. Sidekick isn't running on it.", unreachable: true)
    XCTAssertNil(off.error, "No error card for a PC that is off")
    XCTAssertEqual(off.level, "warning", "Not counted by App health")
    let broken = Outbox.outcome(why: "The backend had an error (500).", unreachable: false)
    XCTAssertEqual(broken.error, "The backend had an error (500).", "A PC that answered with an error is an error")
    XCTAssertEqual(broken.level, "error")
    // With no error the state is offline: the resolver puts error above offline, so a hold
    // that set lastError would have turned the lens red.
    XCTAssertEqual(
      SidekickState.resolve(listening: false, busy: false, speaking: false, paused: false, error: false, offline: true),
      .offline)
  }

  func testThePCOfflineStateIsCalmAmberAndSaysSo() {
    XCTAssertEqual(SidekickState.offline.word, "PC offline")
    XCTAssertNotEqual(SidekickState.offline.hex, SidekickState.error.hex, "Not red")
    XCTAssertNotEqual(SidekickState.offline.hex, SidekickState.paused.hex, "Paused keeps its own amber")
    XCTAssertNotEqual(SidekickState.offline.hex, 0x8A94A8, "Not the old grey")
    XCTAssertNotNil(UIImage(systemName: SidekickState.offline.symbol))
  }

  func testTheOneCardNamesWhatWaits() {
    XCTAssertEqual(OfflineWords.title, "PC offline")
    XCTAssertEqual(OfflineWords.lines(HeldCommands(kept: 1)), ["1 note waits here until the PC is back."])
    XCTAssertEqual(OfflineWords.lines(HeldCommands(kept: 3)), ["3 notes wait here until the PC is back."])
    XCTAssertEqual(OfflineWords.lines(HeldCommands(trying: 1)), ["1 question is being tried for a minute."])
    XCTAssertEqual(
      OfflineWords.lines(HeldCommands(unsent: 1)), ["1 question wasn\u{2019}t sent. Tap Send on it once the PC is back."])
    XCTAssertEqual(
      OfflineWords.lines(HeldCommands(kept: 2, trying: 1, unsent: 2)),
      [
        "2 notes wait here until the PC is back.", "1 question is being tried for a minute.",
        "2 questions weren\u{2019}t sent. Tap Send on each once the PC is back.",
      ])
    // Nothing waiting: the rules, so the card fits both cases before anything is sent.
    let empty = OfflineWords.text(HeldCommands())
    XCTAssertTrue(empty.contains("Notes wait here"), empty)
    XCTAssertTrue(empty.contains("tap on Send"), empty)
    for held in [HeldCommands(kept: 1), HeldCommands(unsent: 2), HeldCommands()] {
      XCTAssertFalse(OfflineWords.text(held).contains("502"))
    }
  }

  func testTheOutboxCountsEachGroup() throws {
    let clock = Clock(start.addingTimeInterval(5))
    let box = outbox(clock)
    try box.add(command("note", "remember the spare key is in the blue bowl", .keep), jpeg: nil)
    try box.add(command("q1", "what's two plus two", .expire), jpeg: nil)
    try box.add(command("q2", "what's the capital of Peru", .expire), jpeg: nil)
    try box.add(command("old", "log this receipt", nil), jpeg: nil)
    XCTAssertEqual(box.held, HeldCommands(kept: 2, trying: 2, unsent: 0), "A command from an older build is kept")
    clock.now = start.addingTimeInterval(90)
    XCTAssertEqual(box.held, HeldCommands(kept: 2, trying: 0, unsent: 2), "After a minute the questions wait for Send")
  }

  // MARK: - 2. Skip or Turn on takes effect at once

  /// The phone test: a tap during the spoken question only counted when the sentence ended,
  /// because the check awaited the sentence after the tap.
  @MainActor
  func testATapDuringTheQuestionEndsTheSentenceAndTheStepMovesOn() async {
    let answer = Pending<Bool>()
    let sentence = Pending<Bool>()
    var stopped = false
    var sentenceEnded = false
    let began = Date()
    let tapped = await GlassesCheck.askOffer(
      say: {
        // Skip is tapped while the sentence is still being spoken (the answer's waiter is
        // registered before this runs), and the sentence goes on until it is cut.
        answer.resolve(false)
        _ = await sentence.wait(upTo: 5, for: "a test sentence")
        sentenceEnded = true
      },
      stopSaying: {
        stopped = true
        sentence.resolve(true)
      },
      answer: answer, seconds: 10, what: "a test offer")
    XCTAssertEqual(tapped, false, "Skip was tapped")
    XCTAssertTrue(stopped, "The tap cuts the sentence")
    XCTAssertTrue(sentenceEnded, "The sentence ended because it was cut, not because its time ran out")
    XCTAssertLessThan(Date().timeIntervalSince(began), 4, "The step moves on with the tap, not 5 s later at the end of the sentence")
  }

  @MainActor
  func testNoAnswerLetsTheSentenceFinishAndSkips() async {
    let answer = Pending<Bool>()
    var stopped = false
    let tapped = await GlassesCheck.askOffer(
      say: {}, stopSaying: { stopped = true }, answer: answer, seconds: 0.05, what: "a test offer")
    XCTAssertNil(tapped)
    XCTAssertFalse(stopped, "Nothing to cut when the time ran out")
  }

  // MARK: - 3. App health counts real problems only

  func testOnlyTheAppsOwnFailuresAreErrorsInTheCheck() {
    var steps = CheckStep.all
    XCTAssertEqual(CheckSummary.level(steps), "info")
    func fail(_ id: String) {
      let index = steps.firstIndex { $0.id == id }!
      steps[index].result = .fail
    }
    fail("mic_route")
    fail("speaker")
    for step in steps {
      XCTAssertEqual(CheckSummary.level(of: step), step.result == .fail ? "warning" : "info", step.id)
    }
    XCTAssertEqual(CheckSummary.level(steps), "warning", "Mock glasses offer no microphone or speaker: not an app error")
    fail("photo")
    XCTAssertEqual(CheckSummary.level(of: steps.first { $0.id == "photo" }!), "error")
    XCTAssertEqual(CheckSummary.level(steps), "error", "A failed photo is the app's to look at")
  }

  // MARK: - 4. Memory in the background

  /// The first MetricKit report showed two background exits for memory pressure. Recent kept
  /// the photo bytes of every reply for ever; only the newest card shows its photo.
  func testOlderRepliesDropTheirPhotoBytesButNotTheNewestOrOneStillOnItsWay() {
    let bytes = Data(repeating: 1, count: 16)
    var items = [
      HistoryItem(id: "new", transcript: "what is this", state: .done, photo: bytes),
      HistoryItem(id: "old", transcript: "log this receipt", state: .done, photo: bytes),
      HistoryItem(id: "queued", transcript: "remember this", state: .queued, photo: bytes),
      HistoryItem(id: "unsent", transcript: "what's this worth", state: .unsent, photo: bytes),
      HistoryItem(id: "working", transcript: "what's this", state: .working, photo: bytes),
      HistoryItem(id: "failed", transcript: "read this", state: .failed, photo: bytes),
      HistoryItem(id: "none", transcript: "what's the time", state: .done),
    ]
    let trimmed = MemoryTrim.trimmed(items)
    XCTAssertEqual(trimmed.dropped, 2, "The old done reply and the failed one")
    XCTAssertEqual(trimmed.held, 3, "queued, unsent and working")
    XCTAssertEqual(trimmed.items.map { $0.photo != nil }, [true, false, true, true, true, false, false])
    XCTAssertEqual(trimmed.items.map(\.id), items.map(\.id), "Nothing else changes")
    // Nothing to drop: the same list back.
    items = trimmed.items
    XCTAssertEqual(MemoryTrim.trimmed(items).dropped, 0)
    XCTAssertEqual(MemoryTrim.trimmed([]).dropped, 0)
  }

  /// Dec 19 phone test: "remember the spare key is in the blue bowl" with the PC off was held
  /// with its photo, and going to the background logged photos_dropped 1. A command's photo is
  /// let go only once the PC has it or its copy is on disk.
  func testAPhotoThePCHasNotGotIsNeverDropped() {
    let bytes = Data(repeating: 1, count: 16)
    let items = [
      HistoryItem(id: "newest", transcript: "what time is it", state: .done),
      HistoryItem(id: "held", transcript: "remember the spare key is in the blue bowl", state: .queued, photo: bytes),
      HistoryItem(id: "notsent", transcript: "what's this worth", state: .unsent, photo: bytes),
      HistoryItem(id: "sending", transcript: "what's this", state: .working, photo: bytes),
      HistoryItem(id: "old", transcript: "what is this", state: .done, photo: bytes),
    ]
    let trimmed = MemoryTrim.trimmed(items)
    XCTAssertEqual(trimmed.dropped, 1, "only the old answered one")
    XCTAssertEqual(trimmed.held, 3, "the background log says how many were kept for this reason")
    XCTAssertEqual(trimmed.items.map { $0.photo != nil }, [false, true, true, true, false])
  }

  func testTheFootprintIsReadInMegabytes() {
    let footprint = MemoryUse.footprintMB()
    XCTAssertNotNil(footprint)
    XCTAssertGreaterThan(footprint ?? 0, 0)
    XCTAssertLessThan(footprint ?? 0, 10_000, "MB, not bytes")
    XCTAssertEqual(MemoryUse.logData()["footprint_mb"], "\(footprint ?? -1)")
  }

  /// MetricKit's daily memory numbers reach the PC as `health/memory`.
  func testTheDailyMemoryReportIsReadFromMetricKit() throws {
    let json = Data(
      #"""
      {
        "timeStampBegin": "2026-12-17 08:00:00 +0000",
        "timeStampEnd": "2026-12-18 07:59:00 +0000",
        "metaData": {"appBuildVersion": "65", "osVersion": "iPhone OS 26.7.3 (23H123)", "deviceType": "iPhone17,3"},
        "memoryMetrics": {
          "peakMemoryUsage": "184,320 kB",
          "averageSuspendedMemory": {"averageValue": "102,400 kB", "standardDeviation": 0, "sampleCount": 500}
        }
      }
      """#.utf8)
    let received = ISO8601DateFormatter().date(from: "2026-12-18T08:00:00Z")!
    let reports = HealthParser.metrics(json, received: received)
    XCTAssertEqual(reports.map(\.kind), [.memory])
    let memory = try XCTUnwrap(reports.first)
    XCTAssertEqual(memory.counts, ["peak_mb": 180, "suspended_mb": 100])
    XCTAssertEqual(memory.message, "Memory in this report: peak 180 MB, 100 MB on average while suspended")
    XCTAssertEqual(memory.data["peak_mb"], "180")
    XCTAssertEqual(memory.data["device"], "iPhone17,3")
    // A payload without memory numbers adds no report.
    XCTAssertEqual(HealthParser.metrics(Data(#"{"timeStampEnd": "2026-12-18 07:59:00 +0000"}"#.utf8), received: received), [])
  }

  func testAmountsOfMemoryAreReadAsMetricKitWritesThem() {
    XCTAssertEqual(HealthParser.megabytes("184,320 kB") ?? 0, 180, accuracy: 0.001)
    XCTAssertEqual(HealthParser.megabytes("1.5 GB") ?? 0, 1536, accuracy: 0.001)
    XCTAssertEqual(HealthParser.megabytes("200 MB"), 200)
    XCTAssertEqual(HealthParser.megabytes(NSNumber(value: 1_048_576)), 1)
    XCTAssertEqual(HealthParser.megabytes("1048576"), 1)
    XCTAssertNil(HealthParser.megabytes("a lot"))
    XCTAssertNil(HealthParser.megabytes("12 parsecs"))
    XCTAssertNil(HealthParser.megabytes(nil))
  }

  /// The battery reading in the pocket log, every ten minutes on battery.
  func testTheDrainMeterReadsEveryTenMinutesOnBattery() {
    var meter = PocketDrainMeter()
    meter.reset(level: 0.80, now: start)
    XCTAssertNil(meter.take(level: 0.79, unplugged: true, now: start.addingTimeInterval(300)), "Too soon to say")
    let first = meter.take(level: 0.78, unplugged: true, now: start.addingTimeInterval(600))
    XCTAssertEqual(first, PocketDrainMeter.Reading(text: "12.0% an hour over 10 min", from: 80, to: 78))
    XCTAssertNil(meter.take(level: 0.77, unplugged: true, now: start.addingTimeInterval(900)), "Once in ten minutes")
    XCTAssertNotNil(meter.take(level: 0.76, unplugged: true, now: start.addingTimeInterval(1200)))
    // Charging starts the measurement again, from the level at unplugging.
    XCTAssertNil(meter.take(level: 0.90, unplugged: false, now: start.addingTimeInterval(1800)))
    XCTAssertNil(meter.take(level: 0.89, unplugged: true, now: start.addingTimeInterval(2100)), "Only 5 min since unplugging")
    let after = meter.take(level: 0.88, unplugged: true, now: start.addingTimeInterval(2400))
    XCTAssertEqual(after?.from, 90)
    // A phone that reports no battery level says nothing.
    var blind = PocketDrainMeter()
    blind.reset(level: -1, now: start)
    XCTAssertNil(blind.take(level: -1, unplugged: true, now: start.addingTimeInterval(1200)))
  }

  // MARK: - 5. The hold's catch-up wait

  /// The phone test: "what's two plus two" let go at 2.2 s had heard "What's 2", and the
  /// old rule returned at once because the words had stood still for 0.3 s before the release.
  func testTheCatchUpWaitsForTheRecogniserAfterTheRelease() {
    let rule = HoldCatchUp(quiet: 0.3, least: 0.4, most: 1.2)
    // Words that stood still before the release count for nothing: the wait starts at the release.
    let released = start
    XCTAssertEqual(HoldCatchUp.still(heardAt: released.addingTimeInterval(-0.5), released: released, now: released), 0)
    XCTAssertEqual(
      HoldCatchUp.still(heardAt: released.addingTimeInterval(-0.5), released: released, now: released.addingTimeInterval(0.2)),
      0.2, accuracy: 0.001, "Counted from the release, not from the last word")
    XCTAssertEqual(
      HoldCatchUp.still(heardAt: released.addingTimeInterval(0.35), released: released, now: released.addingTimeInterval(0.5)),
      0.15, accuracy: 0.001, "Counted from a word that came after the release")
    XCTAssertEqual(rule.nextWait(elapsed: 0, still: 0) ?? -1, 0.4, accuracy: 0.001)
    XCTAssertEqual(rule.ends(updates: []), 0.4, accuracy: 0.001, "Nothing more comes: the least wait")
    // "plus two" arrives 0.35 s after the release: the wait goes on until the words stand still.
    XCTAssertEqual(rule.ends(updates: [0.35]), 0.65, accuracy: 0.001)
    // Words still arriving: at most 1.2 s.
    XCTAssertEqual(rule.ends(updates: [0.2, 0.4, 0.6, 0.8, 1.0, 1.1]), 1.2, accuracy: 0.001)
    // An update right at the release, then nothing: the least wait covers the quiet.
    XCTAssertEqual(rule.ends(updates: [0.05]), 0.4, accuracy: 0.001)
  }

  /// CI run 50377651711: the test above hung for its whole time allowance. After the update at
  /// 0.35 s the clock stood at 0.6499999999999999, the words had stood "still" for a hair under
  /// 0.3 s, and the 5e-17 s wait that asked for could not be added to the clock. A wait under
  /// a millisecond is done.
  func testAWaitTooShortToTakeIsDone() {
    let rule = HoldCatchUp(quiet: 0.3, least: 0.4, most: 1.2)
    XCTAssertNil(rule.nextWait(elapsed: 0.35 + 0.3, still: (0.35 + 0.3) - 0.35))
    XCTAssertNil(rule.nextWait(elapsed: 0.4 - 1e-15, still: 0.5))
    // Every wait the rule asks for is at least a millisecond.
    for elapsed in stride(from: 0.0, through: 1.3, by: 0.013) {
      for still in stride(from: 0.0, through: 0.5, by: 0.007) {
        if let wait = rule.nextWait(elapsed: elapsed, still: still) {
          XCTAssertGreaterThanOrEqual(wait, HoldCatchUp.leastWait, "elapsed \(elapsed) still \(still)")
        }
      }
    }
    // Timelines whose sums do not land on round numbers all end.
    for first in stride(from: 0.01, through: 0.6, by: 0.01) {
      let end = rule.ends(updates: [first, first + 0.1])
      XCTAssertGreaterThanOrEqual(end, 0.4 - 0.001)
      XCTAssertLessThanOrEqual(end, 1.2 + 0.001)
    }
  }

  func testTheCatchUpRuleComesFromTheTuning() {
    var tuning = Tuning()
    tuning.hold_quiet_s = 0.5
    tuning.hold_min_s = 0.6
    tuning.hold_max_s = 2
    XCTAssertEqual(HoldCatchUp(tuning), HoldCatchUp(quiet: 0.5, least: 0.6, most: 2))
    XCTAssertEqual(HoldCatchUp(Tuning()), HoldCatchUp(quiet: 0.3, least: 0.4, most: 1.2), "The built-in numbers")
  }

  @MainActor
  func testAWarningIsLoggedAtItsOwnLevel() {
    let logger = RemoteLogger()
    logger.log("warning", "pocket", "was_suspended", "40 s")
    XCTAssertEqual(logger.recent.last?.level, "warning")
    // The short form exists and uses that level.
    Log.warn("pocket", "was_suspended", "41 s")
    XCTAssertEqual(RemoteLogger.shared.recent.last?.level, "warning")
    XCTAssertEqual(RemoteLogger.shared.recent.last?.event, "was_suspended")
  }
}
