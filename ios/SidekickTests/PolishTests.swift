import XCTest

@testable import Sidekick

/// Round B.3 Part C: the design polish round, and the mock clip writer it starts with.
final class PolishTests: XCTestCase {
  // MARK: - The mock clip pump

  /// A writer input that is busy until the test says otherwise, like a simulator's encoder
  /// under load. It takes `burst` frames, then is full again.
  private final class SlowSink: FrameSink, @unchecked Sendable {
    let burst: Int
    let asked = XCTestExpectation(description: "the pump asked to be told when the input is ready")
    private(set) var appended: [Int] = []
    private(set) var finished = false
    private var ready = false
    private var queue: DispatchQueue?
    private var block: (@Sendable () -> Void)?

    init(burst: Int) { self.burst = burst }

    var isReadyForMoreMediaData: Bool { ready }

    func requestMediaDataWhenReady(on queue: DispatchQueue, using block: @escaping @Sendable () -> Void) {
      self.queue = queue
      self.block = block
      asked.fulfill()
    }

    func append(frame index: Int) -> Bool {
      appended.append(index)
      if appended.count % burst == 0 { ready = false }
      return true
    }

    func markAsFinished() { finished = true }

    /// The encoder has room again: on the pump's queue, as AVFoundation does it.
    func makeRoom() {
      queue?.async {
        self.ready = true
        self.block?()
      }
    }
  }

  /// The flaky test's cause (run 50501701600): the old writer polled every 5 ms and gave up
  /// after about 10 s on one frame. The pump instead waits for the input's ready signal, so
  /// however long the input stays full, every frame is written once and in order. Without the
  /// fix nothing asks for the signal and this test fails at the first wait.
  func testTheMockClipWaitsForTheWriterInsteadOfPolling() async throws {
    let sink = SlowSink(burst: 5)
    let pump = Task { try await FramePump.run(sink, frames: 20, timeLimit: 30) }
    await fulfillment(of: [sink.asked], timeout: 5)
    for _ in 0..<4 { sink.makeRoom() }
    try await pump.value
    XCTAssertEqual(sink.appended, Array(0..<20))
    XCTAssertTrue(sink.finished)
  }

  /// One limit for the whole clip, and its message says how far it got.
  func testAMockClipThatNeverGetsRoomStopsAtTheTimeLimit() async {
    let sink = SlowSink(burst: 5)
    do {
      try await FramePump.run(sink, frames: 20, timeLimit: 0.2)
      XCTFail("a writer that never has room can't finish")
    } catch {
      XCTAssertEqual(error.localizedDescription, "The mock video writer stalled after 0 of 20 frames.")
    }
    XCTAssertFalse(sink.finished)
  }
}
