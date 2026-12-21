import XCTest

@testable import Sidekick

/// Two bugs from the AppModel review of Dec 20: a pause sent the words heard so far, and the
/// offline queue sent without the one-reply-at-a-time rule, so two replies could run at once.
@MainActor
final class PauseAndQueueTests: XCTestCase {
  // MARK: - A pause drops what was heard

  func testPauseDuringTalkDropsTheWords() {
    XCTAssertEqual(ListeningRules.release("remember to buy milk", paused: true, fragment: false), .paused)
    XCTAssertEqual(ListeningRules.release("remember to buy milk", paused: false, fragment: false), .send)
    XCTAssertEqual(ListeningRules.release("", paused: false, fragment: true), .nothing)
    XCTAssertEqual(ListeningRules.release("the", paused: false, fragment: true), .fragment)
  }

  // MARK: - The queue waits for a running reply

  private var busy = false
  private var sent: [String] = []
  private var busyWhileSending: [Bool] = []

  private func sender(_ outbox: Outbox) -> QueueSender {
    QueueSender(
      outbox: outbox,
      claim: { [unowned self] in
        guard !self.busy else { return false }
        self.busy = true
        return true
      },
      release: { [unowned self] in self.busy = false },
      deliver: { [unowned self] command, _, _ in
        self.busyWhileSending.append(self.busy)
        self.sent.append(command.id)
        outbox.remove(command.id)
      })
  }

  private func outbox(with ids: [String]) throws -> Outbox {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
    let outbox = Outbox(queue: OfflineQueue(folder: folder))
    // Distinct times: the queue is sent oldest first.
    for (n, id) in ids.enumerated() {
      var command = PendingCommand(id: id, transcript: "remember the milk", time: "2026-12-20T10:00:0\(n)Z", hasImage: false)
      command.offline = .keep
      try outbox.add(command, jpeg: nil)
    }
    return outbox
  }

  func testDrainWaitsWhileAReplyIsRunning() async throws {
    let outbox = try outbox(with: ["a", "b"])
    busy = true
    await sender(outbox).drain()
    XCTAssertEqual(sent, [])
    XCTAssertEqual(outbox.waiting.count, 2)
  }

  func testDrainIsBusyWhileItSends() async throws {
    let outbox = try outbox(with: ["a", "b"])
    await sender(outbox).drain()
    XCTAssertEqual(sent, ["a", "b"])
    XCTAssertEqual(busyWhileSending, [true, true])
    XCTAssertFalse(busy)
  }

  func testSendByHandWaitsWhileAReplyIsRunning() throws {
    let outbox = try outbox(with: ["a"])
    busy = true
    var started = false
    sender(outbox).sendByHand("a") { _ in started = true }
    XCTAssertFalse(started)
    XCTAssertEqual(sent, [])
  }
}
