import XCTest

@testable import Sidekick

/// Round A.3: commands the PC didn't get (kept, expired, sent by hand), one send at a time per
/// command, presses that arrive before the controls, a stopped PC read as "not reachable", and
/// Vision kept off the main thread.
final class RoundA3Tests: XCTestCase {
  private let start = ISO8601DateFormatter().date(from: "2026-12-18T05:02:09Z")!

  private func rules() -> PhotoRules {
    PhotoRules(
      rules: [
        .init(pattern: "\\breceipt\\b", mode: "receipt", photo: true, camera: "hq_photo", no_photo: [], offline: "keep"),
        .init(pattern: "\\btrivia\\b", mode: "games", photo: false, camera: "none", no_photo: [], offline: "expire"),
        // Rules saved from a PC older than Round A.3 have no `offline`.
        .init(pattern: "\\bremind me\\b", mode: "brain", photo: false, camera: "none", no_photo: []),
        .init(pattern: "\\bcompare\\b", mode: "compare", photo: true, camera: "stream", no_photo: []),
      ],
      visual: "\\bthis\\b")
  }

  /// An outbox in a folder of its own, with a clock the test moves.
  private func outbox(_ clock: Clock) -> Outbox {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
    return Outbox(queue: OfflineQueue(folder: folder), now: { clock.now })
  }

  private final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
  }

  private func command(_ id: String, _ said: String, _ kind: OfflineKind?) -> PendingCommand {
    var command = PendingCommand(id: id, transcript: said, time: "2026-12-18T05:02:09Z", hasImage: false)
    command.offline = kind
    return command
  }

  // MARK: - Which commands wait for the PC

  func testAGameExpiresAndAReceiptIsKept() {
    let table = rules()
    XCTAssertEqual(table.offlineKind(for: "let's play trivia"), .expire)
    XCTAssertEqual(table.offlineKind(for: "log this receipt"), .keep)
  }

  func testRulesFromAnOlderPCAreSortedByTheirMode() {
    let table = rules()
    XCTAssertEqual(table.offlineKind(for: "remind me to call the bank"), .keep)
    XCTAssertEqual(table.offlineKind(for: "compare these two"), .expire)
  }

  func testACommandNoRuleMatchesExpires() {
    XCTAssertEqual(rules().offlineKind(for: "what is the tallest mountain"), .expire)
  }

  /// A photo can't be taken again later, so a command with one is always kept (2026-12-18).
  func testACommandWithAPhotoIsKeptWhateverItSays() {
    let table = rules()
    XCTAssertEqual(table.offlineKind(for: "what is the tallest mountain", hasPhoto: true), .keep)
    XCTAssertEqual(table.offlineKind(for: "let's play trivia", hasPhoto: true), .keep)
    XCTAssertEqual(table.offlineKind(for: "let's play trivia", hasPhoto: false), .expire)
  }

  func testTheKindIsKeptInTheQueueOnDisk() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
    try Outbox(queue: OfflineQueue(folder: folder)).add(command("a", "let's play trivia", .expire), jpeg: nil)
    XCTAssertEqual(Outbox(queue: OfflineQueue(folder: folder)).command("a")?.offline, .expire)
  }

  // MARK: - Stale commands

  /// The phone test of Dec 17: "let's play trivia" was queued with the PC off and sent four
  /// minutes later. After a minute it must not be sent by itself any more.
  func testACommandThatNeedsALiveAnswerIsNotSentByItselfAfterAMinute() throws {
    let clock = Clock(start.addingTimeInterval(5))
    let box = outbox(clock)
    try box.add(command("game", "let's play trivia", .expire), jpeg: nil)
    XCTAssertEqual(box.waiting.map(\.id), ["game"], "Still tried in the first minute")
    XCTAssertTrue(box.stale.isEmpty)

    clock.now = start.addingTimeInterval(4 * 60)
    XCTAssertTrue(box.waiting.isEmpty, "Four minutes later it must not be sent by itself")
    XCTAssertEqual(box.stale.map(\.id), ["game"])
    XCTAssertTrue(box.contains("game"), "It stays on the phone for the Send button")
  }

  func testACommandThatSavesSomethingWaitsHoweverLongItTakes() throws {
    let clock = Clock(start.addingTimeInterval(3 * 24 * 3600))
    let box = outbox(clock)
    try box.add(command("receipt", "log this receipt", .keep), jpeg: Data([1, 2, 3]))
    XCTAssertEqual(box.waiting.map(\.id), ["receipt"])
    XCTAssertTrue(box.dropOld().isEmpty)
    XCTAssertEqual(box.photo(for: "receipt"), Data([1, 2, 3]))
  }

  func testACommandQueuedByAnOlderBuildIsKept() throws {
    let clock = Clock(start.addingTimeInterval(3600))
    let box = outbox(clock)
    try box.add(command("old", "what is this", nil), jpeg: nil)
    XCTAssertEqual(box.waiting.map(\.id), ["old"])
  }

  func testAStaleCommandWithATimeThatCannotBeReadIsNotSentByItself() throws {
    let box = outbox(Clock(start))
    var odd = command("odd", "let's play trivia", .expire)
    odd.time = "not a time"
    try box.add(odd, jpeg: nil)
    XCTAssertTrue(box.waiting.isEmpty)
    XCTAssertTrue(box.dropOld().isEmpty, "And it is not thrown away either")
  }

  func testACommandNobodySentIsTakenOffThePhoneAfterADay() throws {
    let clock = Clock(start.addingTimeInterval(23 * 3600))
    let box = outbox(clock)
    try box.add(command("game", "let's play trivia", .expire), jpeg: Data([9]))
    XCTAssertTrue(box.dropOld().isEmpty)
    clock.now = start.addingTimeInterval(25 * 3600)
    XCTAssertEqual(box.dropOld(), ["game"])
    XCTAssertFalse(box.contains("game"))
    XCTAssertNil(box.photo(for: "game"), "Its photo goes with it")
  }

  func testRecentShowsWaitingThenNotSent() throws {
    let clock = Clock(start.addingTimeInterval(5))
    let box = outbox(clock)
    let game = command("game", "let's play trivia", .expire)
    let receipt = command("receipt", "log this receipt", .keep)

    XCTAssertFalse(box.row(for: game, why: "PC not reachable.").unsent)
    // Round B: the row says what becomes of the command; the card above Recent says why.
    XCTAssertEqual(box.row(for: game, why: "PC not reachable.").display, "Tried for a minute, then it waits for a tap on Send.")
    XCTAssertEqual(box.row(for: receipt, why: "PC not reachable.").display, "Sent by itself when the PC is back.")
    XCTAssertTrue(box.row(for: receipt, why: "x").speech.hasPrefix("Saved on this phone"))

    clock.now = start.addingTimeInterval(90)
    XCTAssertTrue(box.row(for: game, why: "x").unsent, "After a minute the card offers Send")
    XCTAssertTrue(box.row(for: game, why: "x").speech.hasPrefix("Not sent"))
    XCTAssertFalse(box.row(for: receipt, why: "x").unsent, "A receipt never goes stale")
  }

  func testWhatThePhoneSays() {
    XCTAssertEqual(Outbox.spoken(.keep), "Got it. I'll send it once your PC's back.")
    XCTAssertEqual(Outbox.spoken(.expire), "I can't reach your PC right now.")
    // Both are kept as audio in the PC's voice, so they can be said while the PC is off.
    XCTAssertTrue(StockPhrases.lines.contains(Outbox.spoken(.keep)))
    XCTAssertTrue(StockPhrases.lines.contains(Outbox.spoken(.expire)))
  }

  // MARK: - One send at a time per command

  /// CI run 49826401261: one press with the phone locked was sent twice, because the queue
  /// sent the command again while its first reply was still on the way.
  func testACommandOnItsWayIsNotSentASecondTime() {
    let box = outbox(Clock(start))
    XCTAssertTrue(box.begin("a"))
    XCTAssertFalse(box.begin("a"), "The queue must not send it again while the first send is under way")
    XCTAssertTrue(box.begin("b"), "Another command is not held up")
    box.end("a")
    XCTAssertFalse(box.isSending("a"))
    XCTAssertTrue(box.begin("a"), "Once the first send is over it may be tried again")
  }

  // MARK: - A press before the controls are downloaded

  /// CI runs 49696726403 and 49737300543: a capture press that reached the app before the
  /// controls had come from the PC was dropped without a word.
  func testPressesBeforeTheControlsAreHeldAndActedOnInOrder() {
    var early = EarlyInputs<Int>()
    XCTAssertTrue(early.hold("capture_short", 1), "The first one starts the download")
    XCTAssertFalse(early.hold("touch_double", 2), "A second one waits for the same download")
    let held = early.release()
    XCTAssertEqual(held.map { $0.input }, ["capture_short", "touch_double"])
    XCTAssertEqual(held.map { $0.extra }, [1, 2])
    XCTAssertTrue(early.release().isEmpty, "Nothing is acted on twice")
    XCTAssertTrue(early.hold("capture_short", 3), "The next early press starts a new download")
  }

  // MARK: - A stopped PC is "not reachable"

  func testA502FromThePCsProxyMeansNotReachable() {
    for code in [502, 503, 504] {
      guard case .unreachable = BackendError.failed(code) else {
        return XCTFail("\(code) should read as the PC not being reachable")
      }
      XCTAssertTrue(BackendError.failed(code).shouldRetry)
      let text = BackendError.failed(code).localizedDescription
      XCTAssertTrue(text.hasPrefix("PC not reachable."), text)
      XCTAssertFalse(text.contains("had an error"), text)
      // Round B: the code read like a fault on the card ("... (502)").
      XCTAssertFalse(text.contains("\(code)"), text)
    }
    guard case .server(500) = BackendError.failed(500) else {
      return XCTFail("A 500 is still an error in the backend")
    }
  }

  // MARK: - Vision off the main thread

  /// CI run 50248447495: face blur ran on the main thread and held the screen for 30 seconds.
  @MainActor
  func testVisionWorkLeavesTheMainThread() async throws {
    XCTAssertTrue(Thread.isMainThread)
    let ranOnMain = await OffMain.run { Thread.isMainThread }
    XCTAssertFalse(ranOnMain, "Code reading must not hold up the screen")
    let blurOnMain = try await OffMain.attempt { Thread.isMainThread }
    XCTAssertFalse(blurOnMain, "Face blur must not hold up the screen")
  }

  // MARK: - Waiting for an answer instead of looking again and again

  @MainActor
  func testAWaitEndsWithTheAnswerAsSoonAsItComes() async {
    let pending = Pending<Bool>()
    let waiting = Task { await pending.wait(upTo: 60, for: "test") }
    while !pending.isWaiting { await Task.yield() }
    pending.resolve(true)
    let got = await waiting.value
    XCTAssertEqual(got, true)
    XCTAssertFalse(pending.isWaiting)
  }

  @MainActor
  func testAWaitEndsWithNothingWhenItsTimeRunsOut() async {
    let pending = Pending<Bool>()
    let got = await pending.wait(upTo: 0.05, for: "test")
    XCTAssertNil(got)
    XCTAssertFalse(pending.isWaiting)
  }

  @MainActor
  func testAWaitEndsWhenItsTaskIsCancelled() async {
    let pending = Pending<Bool>()
    let waiting = Task { await pending.wait(upTo: 60, for: "test") }
    while !pending.isWaiting { await Task.yield() }
    waiting.cancel()
    let got = await waiting.value
    XCTAssertNil(got)
  }

  @MainActor
  func testAnAnswerWithNobodyWaitingIsNotKeptForTheNextWait() async {
    let pending = Pending<Bool>()
    pending.resolve(true)
    let got = await pending.wait(upTo: 0.05, for: "test")
    XCTAssertNil(got)
  }

  // MARK: - What the glasses check waits on

  @MainActor
  func testAStepTakesOnlyTheInputItWaitsFor() async {
    let waits = CheckWaits()
    XCTAssertFalse(waits.take("capture_short"), "nothing waits yet, so the press is a command")
    let waiting = Task { await waits.waitForInput(60) { $0.hasPrefix("capture") } }
    while !waits.waitingForInput { await Task.yield() }
    XCTAssertFalse(waits.take("touch_double"), "not the input the step waits for")
    XCTAssertTrue(waits.take("capture_short"))
    let got = await waiting.value
    XCTAssertEqual(got, "capture_short")
    XCTAssertFalse(waits.waitingForInput)
    XCTAssertFalse(waits.take("capture_short"), "the step has its input; the next press is a command")
  }

  @MainActor
  func testAStepStopsWaitingForAnInputWhenItsTimeRunsOut() async {
    let waits = CheckWaits()
    let got = await waits.waitForInput(0.05) { _ in true }
    XCTAssertNil(got)
    XCTAssertFalse(waits.waitingForInput)
  }
}
