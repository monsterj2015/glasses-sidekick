import Foundation

/// Sends what waits in the offline queue: by itself once the PC is back, or one command on a tap
/// of Send. One reply at a time, the rule `AppModel.send` keeps: two replies at once share the
/// arriving sentences and are read out mixed.
@MainActor
final class QueueSender {
  private let outbox: Outbox
  /// True if nothing else is replying, and marks the phone busy; `release` clears it.
  private let claim: () -> Bool
  private let release: () -> Void
  /// Sends one command and handles its reply; the Bool is "sent by hand".
  private let deliver: (PendingCommand, Data?, Bool) async -> Void
  private var draining = false

  init(
    outbox: Outbox, claim: @escaping () -> Bool, release: @escaping () -> Void,
    deliver: @escaping (PendingCommand, Data?, Bool) async -> Void
  ) {
    self.outbox = outbox
    self.claim = claim
    self.release = release
    self.deliver = deliver
  }

  /// Sends the waiting commands in order. A reply already running ends the pass; the next
  /// refresh tries again.
  func drain() async {
    guard !draining else { return }
    draining = true
    defer { draining = false }
    for command in outbox.waiting {
      // It may have gone stale while an earlier one was being sent.
      guard !outbox.isStale(command) else { continue }
      guard claim() else {
        Log.info("command", "drain_busy", "", ["id": command.id])
        return
      }
      await deliver(command, outbox.photo(for: command.id), false)
      release()
      // Stop at the first one that is still stuck; the rest would fail the same way.
      if outbox.contains(command.id) { break }
    }
  }

  /// The Send button on a command that was not sent: one more try, now. `starting` runs once
  /// it is sure to go, before the reply.
  func sendByHand(_ id: String, starting: (String) -> Void) {
    guard let command = outbox.command(id), !outbox.isSending(id) else { return }
    // The button is off while busy; this is the same rule for a tap that slips through.
    guard claim() else {
      Log.info("command", "send_by_hand_busy", "", ["id": id])
      return
    }
    Log.info("command", "send_by_hand", "", ["id": id])
    starting(id)
    Task {
      await deliver(command, outbox.photo(for: id), true)
      release()
    }
  }
}
