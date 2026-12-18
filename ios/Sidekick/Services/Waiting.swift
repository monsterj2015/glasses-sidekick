import Foundation

/// One answer that code waits for, in place of looking again every fraction of a second.
/// `wait` returns the answer when `resolve` is called, or nil when the time limit runs out
/// (which is logged, unless running out is `expected`: the words standing still after the talk
/// button is let go) or the waiting task is cancelled. One waiter at a time.
@MainActor
final class Pending<Value: Sendable> {
  private var waiter: CheckedContinuation<Value?, Never>?
  private var limit: Task<Void, Never>?

  var isWaiting: Bool { waiter != nil }

  func wait(upTo seconds: TimeInterval, for what: String, expected: Bool = false) async -> Value? {
    finish(nil)
    return await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Value?, Never>) in
        guard !Task.isCancelled else {
          continuation.resume(returning: nil)
          return
        }
        waiter = continuation
        limit = Task { [weak self] in
          // The time limit itself. Cancelled, and so cut short, when the answer comes first.
          try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
          guard !Task.isCancelled else { return }
          if !expected { Log.info("wait", "timed_out", what, ["seconds": String(format: "%.0f", seconds)]) }
          self?.finish(nil)
        }
      }
    } onCancel: {
      Task { @MainActor [weak self] in self?.finish(nil) }
    }
  }

  /// Hands the answer to whoever is waiting. Without a waiter it does nothing.
  func resolve(_ value: Value) { finish(value) }

  private func finish(_ value: Value?) {
    limit?.cancel()
    limit = nil
    waiter?.resume(returning: value)
    waiter = nil
  }
}
